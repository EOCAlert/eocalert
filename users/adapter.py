"""How django-allauth behaves for EOCAlert: its wording, and no sign-up."""

from typing import Any

from allauth.account.adapter import DefaultAccountAdapter
from django.http import HttpRequest
from django.utils.translation import gettext_lazy as _


class AccountAdapter(DefaultAccountAdapter):
    # EOCAlert's own wording for the two sign-in errors people see.
    error_messages = DefaultAccountAdapter.error_messages | {
        "email_password_mismatch": _(
            "That email address and password don't match. Please try again."
        ),
        "too_many_login_attempts": _(
            "Too many failed attempts. Please wait a few minutes, then try again."
        ),
    }

    def is_open_for_signup(self, request: HttpRequest) -> bool:
        # Admins add operators in the admin screens.
        return False

    def add_message(self, *args: Any, **kwargs: Any) -> None:
        # No "Successfully signed in" notes: EOCAlert's pages don't show them, so
        # they would only pile up in the session.
        return
