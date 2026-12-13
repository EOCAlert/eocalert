"""The home screen, and where its buttons lead."""

from django.core.exceptions import PermissionDenied
from django.http import HttpRequest, HttpResponse
from django.shortcuts import render
from django.utils.translation import gettext as _

from .models import User


def signed_in_user(request: HttpRequest) -> User:
    """The signed-in user. LoginRequiredMiddleware has already turned others away."""
    if not isinstance(request.user, User):
        raise PermissionDenied
    return request.user


def home(request: HttpRequest) -> HttpResponse:
    return render(request, "home.html")


def eoc(request: HttpRequest) -> HttpResponse:
    if not signed_in_user(request).is_eoc:
        raise PermissionDenied
    return render(request, "coming_soon.html", {"title": _("EOC Emergency")})


def ess(request: HttpRequest) -> HttpResponse:
    if not signed_in_user(request).is_ess:
        raise PermissionDenied
    return render(request, "coming_soon.html", {"title": _("ESS Emergency")})
