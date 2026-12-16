"""Answer 503 "temporarily unavailable" when the database can't be reached.

Without this it would be an ordinary error, 500. The phone apps treat 503 as a site
that's down for a moment: they show their own offline screen and keep trying. They
never send a form again by themselves, so an alert can't go out twice.

Works the same in dev, where the full error is still in the terminal.
"""

import sys
from collections.abc import Callable
from typing import Any

from django.core.signals import got_request_exception
from django.db import InterfaceError, OperationalError
from django.dispatch import receiver
from django.http import HttpRequest, HttpResponse
from django.template.loader import render_to_string

_DATABASE_DOWN = "eocalert.database_down"


# Django turns an error into a response before any middleware can catch it, so
# this notes the reason at that moment, and the middleware below reads it.
@receiver(got_request_exception)
def note_database_error(request: HttpRequest | None = None, **kwargs: Any) -> None:
    # Mostly a lost or refused connection, but also a query that timed out, for
    # example. A mistake in the code raises other errors, and stays a 500.
    if request and isinstance(sys.exception(), (OperationalError, InterfaceError)):
        request.META[_DATABASE_DOWN] = True


def database_down_middleware(
    get_response: Callable[[HttpRequest], HttpResponse],
) -> Callable[[HttpRequest], HttpResponse]:
    def middleware(request: HttpRequest) -> HttpResponse:
        response = get_response(request)
        if _DATABASE_DOWN in request.META:
            # Rendered without the request: looking up who is signed in would
            # need the database again.
            page = render_to_string("503.html")
            return HttpResponse(page, status=503, headers={"Cache-Control": "no-store"})
        return response

    return middleware
