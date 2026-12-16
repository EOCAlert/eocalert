"""Create the cache table (settings.CACHES), so migrate is the only setup step.

Written by hand: Django's createcachetable is a separate command, easy to forget
on a new server. It does nothing if the table already exists.
"""

from django.core.management import call_command
from django.db import migrations


def create_cache_table(apps, schema_editor):
    call_command("createcachetable", database=schema_editor.connection.alias)


class Migration(migrations.Migration):
    dependencies = [("users", "0001_initial")]

    operations = [
        migrations.RunPython(create_cache_table, migrations.RunPython.noop),
    ]
