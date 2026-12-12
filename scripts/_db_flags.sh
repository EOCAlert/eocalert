# Imported by run.sh, manage.sh, and shell.sh; not run on its own.
# Inside a container, localhost is the container itself. These docker run flags
# connect the app to the local database (scripts/db.sh) by name instead.
if [ -z "$(docker ps --quiet --filter name=^eocalert-db$)" ]; then
  echo "The local database isn't running: start it with scripts/db.sh" >&2
  exit 1
fi
db_flags="--network eocalert -e DATABASE_HOST=eocalert-db -e DATABASE_PORT=5432"
