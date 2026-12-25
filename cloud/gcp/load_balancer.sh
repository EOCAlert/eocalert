#!/usr/bin/env bash
# Put Google's regional load balancer in front of one environment's Cloud Run
# service, at its own address (HOST), with a Google-managed certificate. The
# standard setup's front door (DOMAIN_ROUTING=load_balancer), in the same region
# as the app, so the address, the app and HTTPS stay in that region.
#   cloud/gcp/load_balancer.sh gcp-stg          # create it (using gcp-stg.env)
#   cloud/gcp/load_balancer.sh gcp-stg remove   # remove what's billed by the hour
# Reads cloud/gcp/<name>.env. Needs gcloud, signed in, and a first deploy.
# It skips what already exists. Between tests, stop.sh deletes the two forwarding
# rules (billed by the hour) and start.sh makes them again, at the same IP address.
# remove also gives the IP address back, for a long pause: a later run then needs a
# new A record. Everything else stays (free), so the CNAME record never changes.

# set: how bash runs this script.
#   -e            stop at the first command that fails (not one tested by if, &&, ||, or !)
#   -u            treat an unset variable as a mistake, and stop
#   -o pipefail   a pipeline fails if any command in it fails
set -euo pipefail
cd "$(dirname "$0")/../.."

# shellcheck source=cloud/gcp/_common.sh
. cloud/gcp/_common.sh
load_settings load_balancer.sh "${1:-}" PROJECT_ID REGION DATABASE_SERVICE
action="${2:-}"
case "$action" in
  "" | remove) ;;
  *) fail "Usage: cloud/gcp/load_balancer.sh <name> [remove]" ;;
esac
[ "$DOMAIN_ROUTING" = load_balancer ] || fail "$settings has DOMAIN_ROUTING=$DOMAIN_ROUTING: this script is for load_balancer only."
[ -n "$HOST" ] || fail "Set HOST in $settings: the address people use, such as eocalert.yourmunicipality.ca."
check_tools

# Runs a gcloud command quietly: true if the piece it describes already exists.
#   exists <gcloud describe command>
#   --quiet   never ask, such as to turn on a service
#   "$p"      the project
exists() { gcloud "$@" --quiet "$p" >/dev/null 2>&1; }

# Cloud Run's own address, for the plan and the end.
number="$(gcloud projects describe "$PROJECT_ID" --format='value(projectNumber)')"
run_host="eocalert-$number.$REGION.run.app"

if [ "$action" = remove ]; then
  cat <<EOF
EOCAlert load balancer removal for $PROJECT_ID, as $account

It will:
  - delete the forwarding rules eocalert-https and eocalert-http, if stop.sh hasn't
    already, and the IP address eocalert: these are billed by the hour
  - open the app's own address again: https://$run_host

https://$HOST stops working until load_balancer.sh runs again, with a new IP
address for the A record. The rest stays: it isn't billed.

EOF
  confirm

  for rule in eocalert-https eocalert-http; do
    step "Forwarding rule: $rule"
    if exists compute forwarding-rules describe "$rule" "$r"; then
      # gcloud compute forwarding-rules delete <rule>: delete it.
      #   --quiet     don't ask to confirm (this script already did)
      #   "$r" "$p"   the region and project
      run gcloud compute forwarding-rules delete "$rule" --quiet "$r" "$p"
    else
      echo "Not there."
      echo
    fi
  done

  step "IP address: eocalert"
  if exists compute addresses describe eocalert "$r"; then
    # gcloud compute addresses delete <address>: give the address back.
    #   --quiet     don't ask to confirm (this script already did)
    #   "$r" "$p"   the region and project
    run gcloud compute addresses delete eocalert --quiet "$r" "$p"
  else
    echo "Not there."
    echo
  fi

  step "The app: reachable at its own address again"
  # gcloud run services update <service>: change some of the service's settings.
  #   --ingress=all                             accept requests from anywhere, including https://$run_host
  #   --update-env-vars=TRUSTED_PROXY_COUNT=1   no load balancer adding its address any more
  #   "$r" "$p"                                 the region and project
  run gcloud run services update eocalert --ingress=all --update-env-vars=TRUSTED_PROXY_COUNT=1 "$r" "$p"

  echo "Done: the load balancer is removed. The app is at https://$run_host"
  exit 0
fi

exists run services describe eocalert "$r" ||
  fail "There's no EOCAlert service in $PROJECT_ID yet: run cloud/gcp/deploy.sh $environment first."

cat <<EOF
EOCAlert load balancer for $PROJECT_ID, in $REGION, as $account

It will:
  1. turn on Compute Engine and Certificate Manager
  2. create the network eocalert and its proxy-only subnet, where the load
     balancer runs
  3. reserve an IP address, eocalert, for the A record
  4. ask Google for a certificate for $HOST, which it issues once the CNAME
     record below is added, and renews by itself
  5. send https://$HOST to the Cloud Run service eocalert, and http:// to https://
  6. once the certificate is ACTIVE, close the app's own address
     (https://$run_host), so everything goes through the load balancer
  7. show the two DNS records to add

It skips what already exists. The forwarding rules and the IP address are billed
by the hour. Between tests, stop.sh deletes the rules and start.sh makes them
again; cloud/gcp/load_balancer.sh $environment remove also gives the IP back.

EOF
confirm

step "Turning on the services"
# gcloud services enable: turn on the Google services the load balancer needs.
#   compute.googleapis.com              Compute Engine, which load balancers are part of
#   certificatemanager.googleapis.com   Certificate Manager, for the certificate
#   "$p"                                the project
run gcloud services enable compute.googleapis.com certificatemanager.googleapis.com "$p"

step "Network: eocalert"
if exists compute networks describe eocalert; then
  already
else
  # gcloud compute networks create <network>: a private network for the load balancer.
  #   --subnet-mode=custom   no subnets of its own: only the one below
  #   "$p"                   the project
  run gcloud compute networks create eocalert --subnet-mode=custom "$p"
fi

step "Proxy-only subnet: eocalert-proxy, in $REGION"
if exists compute networks subnets describe eocalert-proxy "$r"; then
  already
else
  # gcloud compute networks subnets create <subnet>: where Google runs the load
  # balancer's proxies, in the region.
  #   --purpose=REGIONAL_MANAGED_PROXY   for regional load balancers only
  #   --role=ACTIVE                      in use
  #   --network                          the network above
  #   --range                            its private addresses, used by nothing else
  #   "$r" "$p"                          the region and project
  run gcloud compute networks subnets create eocalert-proxy --purpose=REGIONAL_MANAGED_PROXY \
    --role=ACTIVE --network=eocalert --range=10.129.0.0/23 "$r" "$p"
fi

step "IP address: eocalert, in $REGION"
new_ip=""
if exists compute addresses describe eocalert "$r"; then
  already
else
  # gcloud compute addresses create <address>: reserve a public IP address.
  #   "$r" "$p"   the region and project
  run gcloud compute addresses create eocalert "$r" "$p"
  new_ip=yes
fi

step "Certificate for $HOST"
if exists certificate-manager dns-authorizations describe eocalert --location="$REGION"; then
  already
else
  # gcloud certificate-manager dns-authorizations create <name>: the CNAME record
  # that proves to Google that this project may have certificates for HOST.
  #   --domain                    the address
  #   --type=per-project-record   a record for this project only (regional ones need it)
  #   --location                  the region
  #   "$p"                        the project
  run gcloud certificate-manager dns-authorizations create eocalert --domain="$HOST" \
    --type=per-project-record --location="$REGION" "$p"
fi
if ! exists certificate-manager certificates describe eocalert --location="$REGION"; then
  # gcloud certificate-manager certificates create <name>: a Google-managed
  # certificate, issued once the CNAME record is found, and renewed by Google.
  #   --domains              the address
  #   --dns-authorizations   the CNAME record above
  #   --location             the region
  #   "$p"                   the project
  run gcloud certificate-manager certificates create eocalert --domains="$HOST" \
    --dns-authorizations=eocalert --location="$REGION" "$p"
fi

step "From the load balancer to the Cloud Run service eocalert"
if exists compute network-endpoint-groups describe eocalert "$r"; then
  already
else
  # gcloud compute network-endpoint-groups create <group>: points at the service.
  #   --network-endpoint-type=serverless   a Cloud Run service, not servers
  #   --cloud-run-service                  which service
  #   "$r" "$p"                            the region and project
  run gcloud compute network-endpoint-groups create eocalert --network-endpoint-type=serverless \
    --cloud-run-service=eocalert "$r" "$p"
fi
if ! exists compute backend-services describe eocalert "$r"; then
  # gcloud compute backend-services create <backend>: what the load balancer sends
  # requests to.
  #   --load-balancing-scheme=EXTERNAL_MANAGED   an external Application Load Balancer
  #   --protocol=HTTP                            ignored for Cloud Run, but needed: the
  #                                              default, TCP, can't hold Cloud Run
  #   "$r" "$p"                                  the region and project
  run gcloud compute backend-services create eocalert --load-balancing-scheme=EXTERNAL_MANAGED \
    --protocol=HTTP "$r" "$p"
fi
# Checked on its own, so a run that stopped between the two commands is fixed by
# running again.
#   --format='value(backends)'   print only what's inside: empty until add-backend
#   "$r" "$p"                    the region and project
if [ -z "$(gcloud compute backend-services describe eocalert --format='value(backends)' "$r" "$p")" ]; then
  # gcloud compute backend-services add-backend <backend>: the group above, inside it.
  #   --network-endpoint-group          the group above
  #   --network-endpoint-group-region   its region
  #   "$r" "$p"                         the region and project
  run gcloud compute backend-services add-backend eocalert --network-endpoint-group=eocalert \
    --network-endpoint-group-region="$REGION" "$r" "$p"
fi
if ! exists compute url-maps describe eocalert "$r"; then
  # gcloud compute url-maps create <map>: send every request to the backend above.
  #   --default-service   the backend
  #   "$r" "$p"           the region and project
  run gcloud compute url-maps create eocalert --default-service=eocalert "$r" "$p"
fi

step "HTTPS: https://$HOST"
if ! exists compute target-https-proxies describe eocalert-https "$r"; then
  # gcloud compute target-https-proxies create <proxy>: decrypts HTTPS with the
  # certificate, then follows the URL map.
  #   --url-map                           the map above
  #   --certificate-manager-certificates  the certificate above
  #   "$r" "$p"                           the region and project
  run gcloud compute target-https-proxies create eocalert-https --url-map=eocalert \
    --certificate-manager-certificates="projects/$PROJECT_ID/locations/$REGION/certificates/eocalert" "$r" "$p"
fi
if exists compute forwarding-rules describe eocalert-https "$r"; then
  already
else
  # gcloud compute forwarding-rules create <rule>: the IP address and port that
  # reach the proxy. Billed by the hour.
  #   --load-balancing-scheme=EXTERNAL_MANAGED   as the backend
  #   --network                                  the network above
  #   --address                                  the IP address above
  #   --target-https-proxy                       the proxy above
  #   --target-https-proxy-region                its region
  #   --ports=443                                HTTPS
  #   "$r" "$p"                                  the region and project
  run gcloud compute forwarding-rules create eocalert-https --load-balancing-scheme=EXTERNAL_MANAGED \
    --network=eocalert --address=eocalert --target-https-proxy=eocalert-https \
    --target-https-proxy-region="$REGION" --ports=443 "$r" "$p"
fi

step "HTTP: http://$HOST, sent to https://"
if ! exists compute url-maps describe eocalert-http "$r"; then
  # gcloud compute url-maps import <map>: a map that only redirects to https://.
  #   --source   its settings, in http-redirect.yaml
  #   --quiet    don't ask to confirm
  #   "$r" "$p"  the region and project
  run gcloud compute url-maps import eocalert-http --source=cloud/gcp/http-redirect.yaml --quiet "$r" "$p"
fi
if ! exists compute target-http-proxies describe eocalert-http "$r"; then
  # gcloud compute target-http-proxies create <proxy>: plain HTTP, to the map above.
  #   --url-map   the redirect map
  #   "$r" "$p"   the region and project
  run gcloud compute target-http-proxies create eocalert-http --url-map=eocalert-http "$r" "$p"
fi
if exists compute forwarding-rules describe eocalert-http "$r"; then
  already
else
  # gcloud compute forwarding-rules create <rule>: port 80 at the same IP address.
  # Billed by the hour, with the HTTPS one.
  #   --load-balancing-scheme=EXTERNAL_MANAGED   as the backend
  #   --network                                  the network above
  #   --address                                  the same IP address
  #   --target-http-proxy                        the HTTP proxy above
  #   --target-http-proxy-region                 its region
  #   --ports=80                                 HTTP
  #   "$r" "$p"                                  the region and project
  run gcloud compute forwarding-rules create eocalert-http --load-balancing-scheme=EXTERNAL_MANAGED \
    --network=eocalert --address=eocalert --target-http-proxy=eocalert-http \
    --target-http-proxy-region="$REGION" --ports=80 "$r" "$p"
fi

# The certificate's state: ACTIVE once Google has issued it.
#   --location                       the region
#   --format='value(managed.state)'  print only the state
#   "$p"                             the project
state="$(gcloud certificate-manager certificates describe eocalert --location="$REGION" \
  --format='value(managed.state)' "$p")"

# Not with a new IP address either, such as after remove: until the A record points
# to it, https://$HOST doesn't work.
step "The app: only through the load balancer"
closed=""
if [ "$state" = ACTIVE ] && [ -z "$new_ip" ]; then
  # gcloud run services update <service>: change some of the service's settings.
  #   --ingress=internal-and-cloud-load-balancing   only the load balancer may reach
  #                                                  it, so https://$run_host stops working
  #   --update-env-vars=TRUSTED_PROXY_COUNT=2       the load balancer adds its own address
  #                                                  to X-Forwarded-For, after the visitor's
  #   "$r" "$p"                                      the region and project
  run gcloud run services update eocalert --ingress=internal-and-cloud-load-balancing \
    --update-env-vars=TRUSTED_PROXY_COUNT=2 "$r" "$p"
  closed=yes
elif [ "$state" = ACTIVE ]; then
  echo "Not yet: the IP address is new, so https://$run_host stays open."
  echo
else
  echo "Not yet: the certificate is $state, so https://$run_host stays open."
  echo
fi

# The two DNS records: the IP address, and the DNS authorization's CNAME.
#   --format='value(…)'   print only these fields
#   --location            the region
#   "$r" "$p"             the region and project
ip="$(gcloud compute addresses describe eocalert --format='value(address)' "$r" "$p")"
cname_name="$(gcloud certificate-manager dns-authorizations describe eocalert --location="$REGION" \
  --format='value(dnsResourceRecord.name)' "$p")"
cname_data="$(gcloud certificate-manager dns-authorizations describe eocalert --location="$REGION" \
  --format='value(dnsResourceRecord.data)' "$p")"

if [ -n "$new_ip" ]; then
  echo "Done. The IP address is new: add these two records at your DNS provider, or"
  echo "update the A record if you had one."
else
  echo "Done. The IP address is the same as before: nothing to change in your DNS if"
  echo "you added these records already."
fi
cat <<EOF
With Cloudflare, both DNS only (grey cloud), so Google can issue and renew the
certificate:

  A       $HOST   $ip
  CNAME   $cname_name   $cname_data

EOF
[ -z "$closed" ] || exit 0
[ "$state" = ACTIVE ] || cat <<EOF
The certificate is usually issued within an hour of the CNAME record. Until then,
https://$HOST shows a certificate error. To check (ACTIVE when it's ready):
  gcloud certificate-manager certificates describe eocalert --location=$REGION --format='value(managed.state)' $p

EOF
echo "Once https://$HOST works, run cloud/gcp/load_balancer.sh $environment again, to close https://$run_host."
