"""EOCAlert's URL routes."""

from django.contrib import admin
from django.contrib.auth import views as auth_views
from django.urls import path
from django.utils.translation import gettext_lazy as _

from users import views

# Admin titles (the defaults say "Django administration").
admin.site.site_header = _("EOCAlert administration")  # the banner on every admin page
admin.site.site_title = _("EOCAlert admin")  # the browser tab, after the page name
admin.site.index_title = _("Site administration")  # the admin home page heading

urlpatterns = [
    path("", views.home, name="home"),
    path("eoc/", views.eoc, name="eoc"),
    path("ess/", views.ess, name="ess"),
    # Django's own sign-in for now: email and password.
    path(
        "sign-in/",
        auth_views.LoginView.as_view(redirect_authenticated_user=True),
        name="login",
    ),
    path("sign-out/", auth_views.LogoutView.as_view(), name="logout"),
    path("admin/", admin.site.urls),
]
