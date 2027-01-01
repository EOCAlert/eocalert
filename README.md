# EOCAlert

[![ci](https://github.com/EOCAlert/eocalert/actions/workflows/ci.yml/badge.svg)](https://github.com/EOCAlert/eocalert/actions/workflows/ci.yml)

EOCAlert is an open-source app that helps a municipality call in its emergency staff and volunteers.
An operator sends an alert by phone call and text message, and a live board shows who is coming.

- **EOC mode** calls in the staff and partners who run the Emergency Operations Center.
- **ESS mode** calls in Emergency Support Services, the volunteers who look after evacuees.

The people being called need no app: a call or a text reaches any phone. Only the few operators who
send alerts sign in, from a browser or one of the phone apps. EOCAlert calls in responders; it
doesn't warn the public.

## Status

**EOCAlert is in early development and can't send alerts yet. Don't rely on it in an emergency.**

| Working now | Not built yet |
|---|---|
| Signing in, with limits on password guesses | The roster of people to call |
| Adding operators and choosing their roles | Sending alerts by call and text |
| The home screen, and the iPhone and Android apps | The live board of who is coming |

It's built with Django, HTMX, Alpine.js, Tailwind CSS, and Postgres.

## Try it on your computer

You need [Git](https://git-scm.com) and [Docker](https://docs.docker.com/get-started/get-docker/). On
Windows, run these commands inside [WSL 2](https://learn.microsoft.com/windows/wsl/install).

1. Get the code and create your settings file. Its values work as they are on your own computer.

   ```bash
   git clone https://github.com/EOCAlert/eocalert.git
   cd eocalert
   cp .env.example .env
   ```

2. Start the local database, and leave it running in this terminal tab. If port 5432 is already in
   use, change `DATABASE_PORT` in `.env` first.

   ```bash
   scripts/db.sh
   ```

3. In a second tab, in the same folder, build the app and create the database tables:

   ```bash
   scripts/build.sh
   scripts/manage.sh migrate
   ```

4. Create the first admin. It asks for an email address, a name, and a password:

   ```bash
   scripts/manage.sh createsuperuser
   ```

5. Start EOCAlert:

   ```bash
   scripts/run.sh
   ```

Open <http://localhost:8000> and sign in. The **Admin** button is where you add operators and choose
their roles. Press Ctrl+C in each tab to stop; your data stays.

After changing the code, run `scripts/build.sh` and `scripts/run.sh` again.

## Run it in the cloud

EOCAlert runs on Google Cloud or AWS. [Terraform](https://developer.hashicorp.com/terraform/install)
makes what it needs, from one settings file per install. You also need your cloud's own tool: the
[gcloud CLI](https://cloud.google.com/sdk/docs/install) or the
[AWS CLI](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html).

1. Copy `local-terraform.example/` to `local-terraform/`. It holds your municipality's own settings,
   so this repository ignores it.
2. Follow the steps at the top of `main.tf` in one of the folders inside it: `gcp-stg/` for Google
   Cloud, or `aws-fargate-stg/` for AWS.

`cloud/terraform.sh` works with every cloud. Each cloud has its own copy of the others, in `cloud/gcp/`
and `cloud/aws/fargate/`.

| Script | What it does |
|---|---|
| `cloud/terraform.sh` | Shows or makes changes to an install: its database, address, and other settings |
| `deploy.sh` | Sends a new version of EOCAlert to an install |
| `manage.sh` | Runs a Django management command on an install |
| `stop.sh`, `start.sh` | Pause an install between tests, and start it again |

## Phone apps

The phone apps are optional. Each is a thin shell that shows your own EOCAlert site full screen:

- [eocalert-ios](https://github.com/EOCAlert/eocalert-ios) for iPhone and iPad
- [eocalert-android](https://github.com/EOCAlert/eocalert-android) for Android

## Check your changes

The checks also need [uv](https://docs.astral.sh/uv/getting-started/installation/), which installs the
right Python version and the development tools. With `scripts/db.sh` running:

```bash
scripts/shared/check.sh
```

GitHub runs the same script on every pull request.

## Scripts

Everything in `scripts/` runs on your own computer. Scripts in `scripts/shared/` also run in CI
(GitHub Actions), so they must work without `.env` and without calling Docker.

| Script | What it does | Runs |
|---|---|---|
| `shared/check.sh` | Lint, format, types, the Terraform files (if Terraform is installed), Django's checks, and the tests — run it before pushing, with `db.sh` running | Locally and in CI |
| `db.sh` | Runs the local Postgres database in a terminal tab; also `psql` and `reset` | Locally |
| `build.sh` | Builds the Docker image | Locally |
| `run.sh` | Runs the app in Docker, in a terminal tab | Locally |
| `manage.sh` | Runs a Django management command in the container | Locally |
| `shell.sh` | Opens a shell in the container | Locally |
| `list_updates.sh` | Lists available package, uv, and GitHub Actions updates | Locally |

## Maintainer

EOCAlert is maintained by John Borchert (john@johnborchert.com). Issues are welcome; see
[CONTRIBUTING](CONTRIBUTING.md).

To report a security problem, use **Report a vulnerability** in this repository's Security tab, not
email or a public issue.

## License

[Apache 2.0](LICENSE). Copies keep the [NOTICE](NOTICE) file.
