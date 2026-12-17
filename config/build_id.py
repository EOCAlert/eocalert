"""Which build of EOCAlert is running, so open pages can tell when there's a newer one.

The Docker build writes a new ID to static/build_id.txt, and static/js/refresh.js
compares it with the ID its page came with. It's a static file, not a page, so
checking it doesn't use the database or keep anyone signed in longer.
"""

from django.conf import settings
from django.http import HttpRequest


def build_id(request: HttpRequest) -> dict[str, str]:
    """Context processor: gives every template `build_id` (empty outside Docker)."""
    return {"build_id": settings.BUILD_ID}
