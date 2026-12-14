"""Tests for the user model, its admin screens, signing in, and the home screen."""

from datetime import timedelta
from unittest.mock import patch

from django.db import IntegrityError
from django.test import TestCase, override_settings
from django.urls import reverse
from django.utils import timezone

from .models import User


class UserModelTests(TestCase):
    def test_operator_has_no_usable_password(self) -> None:
        user = User.objects.create_user("jane@town.ca", name="Jane")
        self.assertFalse(user.has_usable_password())
        self.assertFalse(user.is_staff)
        self.assertFalse(user.is_superuser)

    def test_email_is_required(self) -> None:
        with self.assertRaises(ValueError):
            User.objects.create_user("", name="Jane")

    def test_email_is_unique_whatever_its_capitals(self) -> None:
        User.objects.create_user("jane@town.ca", name="Jane")
        with self.assertRaises(IntegrityError):
            User.objects.create_user("Jane@Town.ca", name="Jane")

    def test_superuser_has_full_access(self) -> None:
        user = User.objects.create_superuser("dev@town.ca", "test-only", name="Dev")
        self.assertTrue(user.is_staff)
        self.assertTrue(user.is_superuser)
        self.assertTrue(user.check_password("test-only"))

    def test_superuser_must_be_staff(self) -> None:
        with self.assertRaises(ValueError):
            User.objects.create_superuser("dev@town.ca", name="Dev", is_staff=False)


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
            "dev@town.ca", "test-only", name="Dev"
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
            {"email": "jane@town.ca", "name": "Jane", "is_eoc": "on"},
        )
        self.assertEqual(response.status_code, 302)
        user = User.objects.get(email="jane@town.ca")
        self.assertTrue(user.is_eoc)
        self.assertFalse(user.is_ess)
        self.assertFalse(user.is_staff)
        self.assertFalse(user.has_usable_password())


@plain_static_files
class SignInTests(TestCase):
    def setUp(self) -> None:
        User.objects.create_superuser("dev@town.ca", "test-only", name="Dev")

    def test_every_page_requires_signing_in(self) -> None:
        for name in ("home", "eoc", "ess"):
            with self.subTest(page=name):
                url = reverse(name)
                self.assertRedirects(
                    self.client.get(url), f"{reverse('login')}?next={url}"
                )

    def test_signing_in_and_out(self) -> None:
        response = self.client.post(
            reverse("login"), {"username": "dev@town.ca", "password": "test-only"}
        )
        self.assertRedirects(response, reverse("home"))
        self.assertRedirects(self.client.post(reverse("logout")), reverse("login"))
        self.assertEqual(self.client.get(reverse("home")).status_code, 302)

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
        response = self.client.post(
            reverse("login"), {"username": "dev@town.ca", "password": "wrong"}
        )
        self.assertEqual(response.status_code, 200)
        self.assertContains(response, 'role="alert"')
        self.assertEqual(self.client.get(reverse("home")).status_code, 302)

    def test_shows_the_version_in_the_phone_apps_only(self) -> None:
        version = "EOCAlert 1.0 (iOS)"
        in_app = self.client.get(
            reverse("login"), headers={"user-agent": "Mozilla/5.0 EOCAlert/1.0 (iOS)"}
        )
        self.assertContains(in_app, version)
        self.assertNotContains(self.client.get(reverse("login")), version)


@plain_static_files
class HomeTests(TestCase):
    def test_each_person_sees_and_opens_only_their_own_areas(self) -> None:
        pages = {
            "is_eoc": reverse("eoc"),
            "is_ess": reverse("ess"),
            "is_staff": reverse("admin:index"),
        }
        for role in (None, *pages):
            user = User.objects.create_user(f"{role}@town.ca", name="Jane")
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
