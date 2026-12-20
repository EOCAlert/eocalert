"""Tests for the user model, its admin screens, signing in, and the home screen."""

import logging
import os
from datetime import timedelta
from unittest.mock import patch

from django.core.exceptions import ImproperlyConfigured
from django.db import (
    IntegrityError,
    OperationalError,
    ProgrammingError,
    connection,
)
from django.http import HttpResponse
from django.test import Client, SimpleTestCase, TestCase, override_settings
from django.urls import NoReverseMatch, reverse
from django.utils import timezone

from config.settings import env_count

from .models import User


class UserModelTests(TestCase):
    def test_operator_has_no_usable_password(self) -> None:
        user = User.objects.create_user("jane@municipality.ca", name="Jane")
        self.assertFalse(user.has_usable_password())
        self.assertFalse(user.is_staff)
        self.assertFalse(user.is_superuser)

    def test_email_is_required(self) -> None:
        with self.assertRaises(ValueError):
            User.objects.create_user("", name="Jane")

    def test_email_is_stored_in_lowercase(self) -> None:
        user = User.objects.create_user("Jane@Municipality.CA", name="Jane")
        self.assertEqual(user.email, "jane@municipality.ca")

    def test_email_is_unique_whatever_its_capitals(self) -> None:
        User.objects.create_user("jane@municipality.ca", name="Jane")
        with self.assertRaises(IntegrityError):
            User.objects.create_user("Jane@Municipality.ca", name="Jane")

    def test_superuser_has_full_access(self) -> None:
        user = User.objects.create_superuser(
            "dev@municipality.ca", "test-only", name="Dev"
        )
        self.assertTrue(user.is_staff)
        self.assertTrue(user.is_superuser)
        self.assertTrue(user.check_password("test-only"))

    def test_superuser_must_be_staff(self) -> None:
        with self.assertRaises(ValueError):
            User.objects.create_superuser(
                "dev@municipality.ca", name="Dev", is_staff=False
            )


# Plain static files: the production storage needs collectstatic to have run.
plain_static_files = override_settings(
    STORAGES={
        "staticfiles": {
            "BACKEND": "django.contrib.staticfiles.storage.StaticFilesStorage"
        }
    }
)


@plain_static_files
class UserAdminTests(TestCase):
    def setUp(self) -> None:
        self.superuser = User.objects.create_superuser(
            "dev@municipality.ca", "test-only", name="Dev"
        )
        self.client.force_login(self.superuser)

    def test_pages_open(self) -> None:
        for url in (
            reverse("admin:users_user_changelist"),
            reverse("admin:users_user_add"),
            reverse("admin:users_user_change", args=[self.superuser.pk]),
        ):
            with self.subTest(url=url):
                self.assertEqual(self.client.get(url).status_code, 200)

    def test_adding_an_operator_sets_no_password(self) -> None:
        response = self.client.post(
            reverse("admin:users_user_add"),
            {"email": "Jane@Municipality.ca", "name": "Jane", "is_eoc": "on"},
        )
        self.assertEqual(response.status_code, 302)
        user = User.objects.get(email="jane@municipality.ca")
        self.assertTrue(user.is_eoc)
        self.assertFalse(user.is_ess)
        self.assertFalse(user.is_staff)
        self.assertFalse(user.has_usable_password())


@plain_static_files
class ErrorPageTests(TestCase):
    def setUp(self) -> None:
        self.client.force_login(
            User.objects.create_user("jane@municipality.ca", name="Jane")
        )
        # Answer with the error page, as for a real visitor, instead of raising.
        self.client.raise_request_exception = False
        # Keep the expected errors out of the test output.
        logging.disable(logging.ERROR)
        self.addCleanup(logging.disable, logging.NOTSET)

    def test_a_lost_database_is_temporary(self) -> None:
        lost = patch.object(
            connection, "ensure_connection", side_effect=OperationalError
        )
        # The same in dev and in production.
        for debug in (False, True):
            with self.subTest(debug=debug), lost, override_settings(DEBUG=debug):
                response = self.client.get(reverse("home"))
                self.assertContains(response, "Temporarily", status_code=503)
                self.assertEqual(response.headers["Cache-Control"], "no-store")
                # The same for a form that was being sent.
                response = sign_in(self.client, "jane@municipality.ca", "any")
                self.assertEqual(response.status_code, 503)
        # It works again by itself once the database is back.
        self.assertEqual(self.client.get(reverse("home")).status_code, 200)

    def test_any_other_error_is_not(self) -> None:
        for error in (ValueError, ProgrammingError):
            with (
                self.subTest(error=error),
                patch("users.views.render", side_effect=error),
            ):
                response = self.client.get(reverse("home"))
                self.assertContains(response, "Something went wrong", status_code=500)


class SettingsTests(SimpleTestCase):
    def test_a_count_must_be_set_to_a_whole_number(self) -> None:
        for value in ("", "one", "-1", "1.5"):
            with (
                self.subTest(value=value),
                patch.dict(os.environ, {"TRUSTED_PROXY_COUNT": value}),
                self.assertRaisesMessage(ImproperlyConfigured, "TRUSTED_PROXY_COUNT"),
            ):
                env_count("TRUSTED_PROXY_COUNT")

    def test_a_count_can_have_a_default(self) -> None:
        with patch.dict(os.environ, {"TRUSTED_PROXY_COUNT": ""}):
            self.assertEqual(env_count("TRUSTED_PROXY_COUNT", default="0"), 0)
        with patch.dict(os.environ, {"TRUSTED_PROXY_COUNT": "1"}):
            self.assertEqual(env_count("TRUSTED_PROXY_COUNT", default="0"), 1)


def sign_in(client: Client, email: str, password: str, ip: str = "") -> HttpResponse:
    """Post the sign-in form, as if from the address ip, when given."""
    headers = {"x-forwarded-for": ip} if ip else {}
    return client.post(
        reverse("account_login"),
        {"login": email, "password": password},
        headers=headers,
    )


@plain_static_files
class SignInTests(TestCase):
    def setUp(self) -> None:
        User.objects.create_superuser("dev@municipality.ca", "test-only", name="Dev")

    def test_every_page_requires_signing_in(self) -> None:
        for name in ("home", "eoc", "ess"):
            with self.subTest(page=name):
                url = reverse(name)
                self.assertRedirects(
                    self.client.get(url), f"{reverse('account_login')}?next={url}"
                )

    def test_signing_in_and_out(self) -> None:
        response = sign_in(self.client, "dev@municipality.ca", "test-only")
        self.assertRedirects(response, reverse("home"))
        self.assertRedirects(
            self.client.post(reverse("account_logout")), reverse("account_login")
        )
        self.assertEqual(self.client.get(reverse("home")).status_code, 302)

    def test_signing_in_goes_back_to_the_page_asked_for(self) -> None:
        response = self.client.post(
            f"{reverse('account_login')}?next={reverse('admin:index')}",
            {"login": "dev@municipality.ca", "password": "test-only"},
        )
        self.assertRedirects(response, reverse("admin:index"))

    def test_email_capitals_dont_matter(self) -> None:
        response = sign_in(self.client, "Dev@Municipality.CA", "test-only")
        self.assertRedirects(response, reverse("home"))

    def test_signed_in_for_two_hours_after_last_use(self) -> None:
        sign_in(self.client, "dev@municipality.ca", "test-only")
        self.assertEqual(self.client.session.get_expiry_age(), 2 * 60 * 60)

    def test_signed_out_two_hours_after_last_use(self) -> None:
        self.client.force_login(User.objects.get())
        start = timezone.now()
        # (minutes since signing in, still signed in?)
        for minutes, signed_in in ((119, True), (238, True), (359, False)):
            now = start + timedelta(minutes=minutes)
            with (
                self.subTest(minutes=minutes),
                patch("django.utils.timezone.now", return_value=now),
            ):
                status = self.client.get(reverse("home")).status_code
                self.assertEqual(status, 200 if signed_in else 302)

    def test_wrong_password_is_refused(self) -> None:
        response = sign_in(self.client, "dev@municipality.ca", "wrong")
        self.assertEqual(response.status_code, 200)
        self.assertContains(response, 'role="alert"')
        self.assertContains(response, "don&#x27;t match")
        self.assertEqual(self.client.get(reverse("home")).status_code, 302)

    def test_inactive_operator_cant_sign_in(self) -> None:
        User.objects.filter(email="dev@municipality.ca").update(is_active=False)
        response = sign_in(self.client, "dev@municipality.ca", "test-only")
        self.assertRedirects(response, reverse("account_inactive"))
        self.assertContains(self.client.get(reverse("account_inactive")), "turned off")
        self.assertEqual(self.client.get(reverse("home")).status_code, 302)

    def test_five_failures_lock_that_email_for_five_minutes(self) -> None:
        # From five different addresses, so only the per-email limit applies.
        for n in range(5):
            sign_in(self.client, "dev@municipality.ca", "wrong", ip=f"203.0.113.{n}")
        # Now even the right password is refused, from anywhere.
        response = sign_in(
            self.client, "dev@municipality.ca", "test-only", ip="203.0.113.9"
        )
        self.assertContains(response, "Too many failed attempts")
        self.assertEqual(self.client.get(reverse("home")).status_code, 302)
        # Five minutes later, it works again.
        later = timezone.now() + timedelta(minutes=5, seconds=1)
        with patch("time.time", return_value=later.timestamp()):
            response = sign_in(self.client, "dev@municipality.ca", "test-only")
        self.assertRedirects(response, reverse("home"))

    def test_signing_in_cancels_its_own_failure_count_only(self) -> None:
        # Four failures, a success, then four more: the success doesn't reset the
        # count, but isn't counted as a failure either.
        for _ in range(4):
            sign_in(self.client, "dev@municipality.ca", "wrong", ip="203.0.113.1")
        self.assertRedirects(
            sign_in(self.client, "dev@municipality.ca", "test-only"), "/"
        )
        self.client.post(reverse("account_logout"))
        response = sign_in(
            self.client, "dev@municipality.ca", "wrong", ip="203.0.113.2"
        )
        self.assertNotContains(response, "Too many failed attempts")
        response = sign_in(
            self.client, "dev@municipality.ca", "wrong", ip="203.0.113.3"
        )
        self.assertContains(response, "Too many failed attempts")

    @override_settings(ALLAUTH_TRUSTED_PROXY_COUNT=1)
    def test_ten_failures_a_minute_lock_that_address(self) -> None:
        for n in range(10):
            sign_in(self.client, f"guess{n}@municipality.ca", "wrong", ip="203.0.113.1")
        response = sign_in(
            self.client, "dev@municipality.ca", "test-only", ip="203.0.113.1"
        )
        self.assertContains(response, "Too many failed attempts")
        # Someone else, from another address, can still sign in.
        response = sign_in(
            self.client, "dev@municipality.ca", "test-only", ip="203.0.113.2"
        )
        self.assertRedirects(response, reverse("home"))

    def test_forwarded_addresses_are_ignored_without_a_trusted_proxy(self) -> None:
        # TRUSTED_PROXY_COUNT is 0: a made-up X-Forwarded-For doesn't dodge the limit.
        for n in range(10):
            sign_in(
                self.client, f"guess{n}@municipality.ca", "wrong", ip=f"203.0.113.{n}"
            )
        response = sign_in(
            self.client, "dev@municipality.ca", "test-only", ip="203.0.113.99"
        )
        self.assertContains(response, "Too many failed attempts")

    def test_thirty_tries_a_minute_is_the_most_from_one_address(self) -> None:
        for _ in range(30):
            self.assertEqual(sign_in(self.client, "", "").status_code, 200)
        response = sign_in(self.client, "dev@municipality.ca", "test-only")
        self.assertContains(response, "Too many attempts", status_code=429)

    def test_admin_signs_in_on_the_same_page(self) -> None:
        admin_login = reverse("admin:login")
        response = self.client.get(admin_login)
        self.assertRedirects(
            response,
            f"{reverse('account_login')}?next={admin_login}",
            fetch_redirect_response=False,
        )

    def test_nobody_can_sign_up(self) -> None:
        with self.assertRaises(NoReverseMatch):
            reverse("account_signup")

    def test_shows_the_version_in_the_phone_apps_only(self) -> None:
        version = "EOCAlert 1.0 (iOS)"
        in_app = self.client.get(
            reverse("account_login"),
            headers={"user-agent": "Mozilla/5.0 EOCAlert/1.0 (iOS)"},
        )
        self.assertContains(in_app, version)
        self.assertNotContains(self.client.get(reverse("account_login")), version)


@plain_static_files
class HomeTests(TestCase):
    def test_each_person_sees_and_opens_only_their_own_areas(self) -> None:
        pages = {
            "is_eoc": reverse("eoc"),
            "is_ess": reverse("ess"),
            "is_staff": reverse("admin:index"),
        }
        for role in (None, *pages):
            user = User.objects.create_user(f"{role}@municipality.ca", name="Jane")
            if role:
                setattr(user, role, True)
                user.save()
            self.client.force_login(user)
            home = self.client.get(reverse("home"))
            for page_role, url in pages.items():
                with self.subTest(role=role, page=url):
                    allowed = role == page_role
                    link = f'href="{url}"'
                    if allowed:
                        self.assertContains(home, link)
                    else:
                        self.assertNotContains(home, link)
                    self.assertEqual(self.client.get(url).status_code == 200, allowed)
