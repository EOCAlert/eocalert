"""EOCAlert's URL routes."""

from django.contrib import admin
from django.urls import path
from django.utils.translation import gettext_lazy as _

# Admin titles (the defaults say "Django administration").
admin.site.site_header = _("EOCAlert administration")  # the banner on every admin page
admin.site.site_title = _("EOCAlert admin")  # the browser tab, after the page name
admin.site.index_title = _("Site administration")  # the admin home page heading

urlpatterns = [
    path("admin/", admin.site.urls),
]
