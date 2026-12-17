"""Tests for recognizing the phone apps, and for the build ID."""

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
