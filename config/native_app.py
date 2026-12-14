"""Is this request from one of EOCAlert's phone apps?

The apps add a tag such as "EOCAlert/1.0 (iOS)" to the browser's user agent on
every request. It's information only: anyone can send the same text, so never use
it to decide what someone may see or do.
"""

import re
from dataclasses import dataclass

from django.http import HttpRequest

_TAG = re.compile(r"\bEOCAlert/(\d{1,4}(?:\.\d{1,4}){0,3}) \((iOS|Android)\)")


@dataclass(frozen=True)
class NativeApp:
    """The phone app showing the site."""

    platform: str  # "iOS" or "Android"
    version: str  # such as "1.0"


def get_native_app(request: HttpRequest) -> NativeApp | None:
    """The phone app that sent the request, or None for an ordinary browser."""
    match = _TAG.search(request.headers.get("User-Agent", ""))
    return NativeApp(platform=match[2], version=match[1]) if match else None


def native_app(request: HttpRequest) -> dict[str, NativeApp | None]:
    """Context processor: gives every template `native_app`."""
    return {"native_app": get_native_app(request)}
