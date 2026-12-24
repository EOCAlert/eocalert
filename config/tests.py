"""Tests for recognizing the phone apps, the build ID, and the cloud settings."""

import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import ClassVar

from django.test import RequestFactory, SimpleTestCase, override_settings
from django.urls import reverse

from .native_app import NativeApp, get_native_app

IPHONE = (
    "Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) "
    "AppleWebKit/605.1.15 (KHTML, like Gecko)"
)


class NativeAppTests(SimpleTestCase):
    def test_recognizes_the_phone_apps(self) -> None:
        for user_agent, expected in (
            (f"{IPHONE} EOCAlert/1.0 (iOS)", NativeApp("iOS", "1.0")),
            ("Mozilla/5.0 EOCAlert/2.10.3 (Android)", NativeApp("Android", "2.10.3")),
            # Ordinary browsers, and tags the apps never send.
            (IPHONE, None),
            ("", None),
            ("EOCAlert/1 CFNetwork/3860.400.51 Darwin/25.4.0", None),
            ("EOCAlert/<b>1</b> (iOS)", None),
            ("EOCAlert/1.0 (Windows)", None),
            ("NotEOCAlert/1.0 (iOS)", None),
        ):
            with self.subTest(user_agent=user_agent):
                request = RequestFactory().get("/", headers={"user-agent": user_agent})
                self.assertEqual(get_native_app(request), expected)

    def test_a_missing_user_agent_is_fine(self) -> None:
        self.assertIsNone(get_native_app(RequestFactory().get("/")))


@override_settings(
    STORAGES={
        "staticfiles": {
            "BACKEND": "django.contrib.staticfiles.storage.StaticFilesStorage"
        }
    }
)
class BuildIdTests(SimpleTestCase):
    def test_pages_say_which_build_they_came_from(self) -> None:
        with override_settings(BUILD_ID="abc123"):
            response = self.client.get(reverse("account_login"))
        self.assertContains(response, 'data-build-id="abc123"')
        self.assertContains(response, 'data-build-id-url="/static/build_id.txt"')

    def test_pages_dont_check_without_a_build(self) -> None:
        with override_settings(BUILD_ID=""):
            response = self.client.get(reverse("account_login"))
        self.assertNotContains(response, "refresh.js")


class CloudSettingsTests(SimpleTestCase):
    """The settings for stg and prd, which the other tests (in dev) never load."""

    def settings_for(
        self,
        app_env: str,
        without: str = "",
        fails: bool = False,
    ) -> dict[str, object]:
        names = [
            "DEBUG",
            "SECURE_PROXY_SSL_HEADER",
            "SECURE_SSL_REDIRECT",
            "SESSION_COOKIE_SECURE",
            "CSRF_COOKIE_SECURE",
            "LANGUAGE_COOKIE_SECURE",
            "SECURE_HSTS_SECONDS",
            "SILENCED_SYSTEM_CHECKS",
        ]
        code = (
            # Django's own settings, so its defaults count too.
            "import json, django; django.setup(); from django.conf import settings as s; "
            f"print(json.dumps({{n: getattr(s, n) for n in {names!r}}}))"
        )
        environment = {
            "PATH": os.environ.get("PATH", ""),
            "DJANGO_SETTINGS_MODULE": "config.settings",
            "APP_ENV": app_env,
            "SECRET_KEY": "test-only",
            "ALLOWED_HOSTS": "eocalert.example.ca",
            "TRUSTED_PROXY_COUNT": "1",
            "DATABASE_NAME": "test",
            "DATABASE_USER": "test",
            "DATABASE_PASSWORD": "test",
            "DATABASE_HOST": "test",
        }
        environment.pop(without, None)
        result = subprocess.run(
            [sys.executable, "-c", code],
            env=environment,
            cwd=Path(__file__).resolve().parent.parent,
            capture_output=True,
            text=True,
            check=False,  # checked below, showing the reason
        )
        if fails:
            self.assertNotEqual(result.returncode, 0)
            return {"error": result.stderr}
        # If the settings can't load, show why.
        self.assertEqual(result.returncode, 0, result.stderr)
        return json.loads(result.stdout)

    def test_the_cloud_uses_https_only(self) -> None:
        for app_env in ("stg", "prd"):
            with self.subTest(app_env=app_env):
                settings = self.settings_for(app_env)
                self.assertFalse(settings["DEBUG"])
                self.assertEqual(
                    settings["SECURE_PROXY_SSL_HEADER"],
                    ["HTTP_X_FORWARDED_PROTO", "https"],
                )
                self.assertTrue(settings["SECURE_SSL_REDIRECT"])
                self.assertTrue(settings["SESSION_COOKIE_SECURE"])
                self.assertTrue(settings["CSRF_COOKIE_SECURE"])
                self.assertTrue(settings["LANGUAGE_COOKIE_SECURE"])
                self.assertEqual(settings["SECURE_HSTS_SECONDS"], 31536000)  # a year
                # Only the two deliberate ones: any other warning must be fixed.
                self.assertEqual(
                    settings["SILENCED_SYSTEM_CHECKS"],
                    ["security.W005", "security.W021"],
                )

    def test_a_computer_doesnt(self) -> None:
        settings = self.settings_for("dev")
        self.assertTrue(settings["DEBUG"])
        # Django's own defaults: http://localhost works, and cookies too.
        self.assertIsNone(settings["SECURE_PROXY_SSL_HEADER"])
        self.assertFalse(settings["SECURE_SSL_REDIRECT"])
        self.assertFalse(settings["SESSION_COOKIE_SECURE"])
        self.assertFalse(settings["CSRF_COOKIE_SECURE"])
        self.assertFalse(settings["LANGUAGE_COOKIE_SECURE"])
        self.assertEqual(settings["SECURE_HSTS_SECONDS"], 0)
        self.assertEqual(settings["SILENCED_SYSTEM_CHECKS"], [])

    def test_the_cloud_needs_allowed_hosts(self) -> None:
        for app_env in ("stg", "prd"):
            with self.subTest(app_env=app_env):
                result = self.settings_for(app_env, without="ALLOWED_HOSTS", fails=True)
                self.assertIn("Set ALLOWED_HOSTS", str(result["error"]))
        # A computer doesn't: localhost works without it.
        self.assertTrue(self.settings_for("dev", without="ALLOWED_HOSTS")["DEBUG"])


class CloudScriptSettingsTests(SimpleTestCase):
    """The checks cloud/gcp/_common.sh makes on a settings file, before anything changes."""

    common = Path(__file__).resolve().parent.parent / "cloud" / "gcp" / "_common.sh"
    valid: ClassVar[dict[str, str]] = {
        "PROJECT": "municipality-eocalert-prd",
        "REGION": "us-east4",
        "DATABASE_SERVICE": "neon",
        "DATABASE_HOST": "ep-example-1.us-east-1.aws.neon.tech",
        "DATABASE_USER": "neondb_owner",
        "HOST": "eocalert.municipality.ca",
        "DOMAIN_ROUTING": "domain_mapping",
        "MIN_INSTANCES": "0",
        "MAX_INSTANCES": "2",
    }

    def load(
        self, environment: str, copy: str = "", script: str = "test.sh", **changes: str
    ) -> subprocess.CompletedProcess[str]:
        """Loads a settings file with these changes, as the named script does.
        With copy, a second settings file of that name has the same values."""
        values = self.valid | changes
        with tempfile.TemporaryDirectory() as folder:
            gcp = Path(folder) / "cloud" / "gcp"
            gcp.mkdir(parents=True)
            text = "".join(f"{k}={v}\n" for k, v in values.items())
            for name in filter(None, [environment, copy]):
                (gcp / f"{name}.env").write_text(text)
            return subprocess.run(
                [
                    "bash",
                    "-c",
                    f'. "{self.common}"; load_settings {script} {environment} && echo "mode=$mode $project_warning"',
                ],
                cwd=folder,
                capture_output=True,
                text=True,
                check=False,
            )

    def test_good_settings_load(self) -> None:
        result = self.load("prd")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn("WARNING", result.stdout)

    def test_a_named_install_loads_with_its_mode(self) -> None:
        for name, mode in [("demo-prd", "prd"), ("demo-stg", "stg")]:
            result = self.load(name, PROJECT=f"municipality-eocalert-{name}")
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn(f"mode={mode}", result.stdout)
            self.assertNotIn("WARNING", result.stdout)

    def test_another_project_name_warns(self) -> None:
        # Projects named by the municipality's own rules.
        for environment, project in [
            ("prd", "qc-municipality-ops-prod-01"),
            ("prd", "municipality-eocalert-prod"),
        ]:
            with self.subTest(environment=environment, project=project):
                result = self.load(environment, PROJECT=project)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn(f"DOESN'T END IN eocalert-{environment}", result.stdout)

    def test_a_copied_settings_file_stops(self) -> None:
        # Two settings files naming the same project, under any naming.
        for environment, copy, project in [
            ("stg", "prd", "municipality-eocalert-prd"),
            ("demo-prd", "prd", "municipality-eocalert-prd"),
            ("stg", "prd", "qc-municipality-ops-prod-01"),
        ]:
            with self.subTest(environment=environment, project=project):
                result = self.load(environment, copy=copy, PROJECT=project)
                self.assertEqual(result.returncode, 1, result.stdout)
                self.assertIn(f"{copy}.env also names {project}", result.stderr)
        # A comment after the value doesn't hide the copy.
        result = self.load(
            "stg", copy="prd", PROJECT="municipality-eocalert-prd   # main"
        )
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn("prd.env also names municipality-eocalert-prd.", result.stderr)

    def test_bad_settings_stop_before_anything_changes(self) -> None:
        for environment, changes, message in [
            # A renamed file that names another install's project.
            ("stg", {"PROJECT": "municipality-eocalert-prd"}, "another install"),
            ("prd", {"PROJECT": "municipality-eocalert-demo-prd"}, "another install"),
            # A name that doesn't say stg or prd.
            ("demo", {}, "Usage"),
            (
                "prd",
                {"DATABASE_HOST": "ep-example-1-pooler.us-east-1.aws.neon.tech"},
                "-pooler",
            ),
            # Only the values .env.example lists, and what each needs.
            ("prd", {"DATABASE_SERVICE": "postgres"}, "must be neon or cloud_sql"),
            ("prd", {"DATABASE_USER": ""}, "set DATABASE_HOST and DATABASE_USER"),
            ("prd", {"DOMAIN_ROUTING": "dns"}, "must be domain_mapping or"),
            ("prd", {"MIN_INSTANCES": "one"}, "whole number"),
            ("prd", {"MAX_INSTANCES": ""}, "whole number"),
            # Anything that could let other addresses in.
            ("prd", {"HOST": "*"}, "HOST"),
            ("prd", {"HOST": "a.ca,b.ca"}, "HOST"),
            ("prd", {"HOST": ".municipality.ca"}, "HOST"),
            ("prd", {"HOST": "https://municipality.ca"}, "HOST"),
            # A quote that stays in the value (the shell keeps an escaped one).
            ("prd", {"DATABASE_USER": 'neon\\"db'}, "quotes"),
        ]:
            with self.subTest(environment=environment, changes=changes):
                result = self.load(environment, **changes)
                self.assertEqual(result.returncode, 1, result.stdout)
                self.assertIn(message, result.stderr)

    def test_only_setup_uses_cloud_sql_so_far(self) -> None:
        cloud_sql = {"DATABASE_SERVICE": "cloud_sql", "DATABASE_TIER": "db-f1-micro"}
        result = self.load("prd", script="setup.sh", **cloud_sql)
        self.assertEqual(result.returncode, 0, result.stderr)
        for script in ("deploy.sh", "manage.sh"):
            with self.subTest(script=script):
                result = self.load("prd", script=script, **cloud_sql)
                self.assertEqual(result.returncode, 1, result.stdout)
                self.assertIn(f"isn't built yet for {script}", result.stderr)
        result = self.load(
            "prd", script="setup.sh", DATABASE_SERVICE="cloud_sql", DATABASE_TIER=""
        )
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn("set DATABASE_TIER", result.stderr)

    def test_only_deploy_refuses_the_load_balancer_so_far(self) -> None:
        for script in ("setup.sh", "manage.sh"):
            with self.subTest(script=script):
                result = self.load("prd", script=script, DOMAIN_ROUTING="load_balancer")
                self.assertEqual(result.returncode, 0, result.stderr)
        result = self.load("prd", script="deploy.sh", DOMAIN_ROUTING="load_balancer")
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn("isn't built yet for deploy.sh", result.stderr)

    def test_windows_line_endings_are_refused(self) -> None:
        with tempfile.TemporaryDirectory() as folder:
            settings = Path(folder) / "cloud" / "gcp" / "prd.env"
            settings.parent.mkdir(parents=True)
            settings.write_text("".join(f"{k}={v}\r\n" for k, v in self.valid.items()))
            result = subprocess.run(
                ["bash", "-c", f'. "{self.common}"; load_settings test.sh prd'],
                cwd=folder,
                capture_output=True,
                text=True,
                check=False,
            )
        self.assertEqual(result.returncode, 1)
        self.assertIn("Windows line endings", result.stderr)

    def test_the_example_loads_once_filled_in(self) -> None:
        # cloud/gcp/.env.example, with only what each municipality must add.
        example = (self.common.parent / ".env.example").read_text()
        for name, value in [
            ("PROJECT", "municipality-eocalert-prd"),
            ("DATABASE_HOST", "ep-example-1.us-east-1.aws.neon.tech"),
            ("DATABASE_USER", "neondb_owner"),
        ]:
            example = example.replace(f"\n{name}=\n", f"\n{name}={value}\n")
        with tempfile.TemporaryDirectory() as folder:
            settings = Path(folder) / "cloud" / "gcp" / "prd.env"
            settings.parent.mkdir(parents=True)
            settings.write_text(example)
            result = subprocess.run(
                ["bash", "-c", f'. "{self.common}"; load_settings test.sh prd'],
                cwd=folder,
                capture_output=True,
                text=True,
                check=False,
            )
        self.assertEqual(result.returncode, 0, result.stderr)
