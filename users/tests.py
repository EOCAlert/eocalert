"""Tests for the user model and its admin screens."""

from django.db import IntegrityError
from django.test import TestCase, override_settings
from django.urls import reverse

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
@override_settings(
    STORAGES={
        "staticfiles": {
            "BACKEND": "django.contrib.staticfiles.storage.StaticFilesStorage"
        }
    }
)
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
