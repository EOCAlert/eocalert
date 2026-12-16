"""EOCAlert's URL routes."""

from allauth.account import views as account_views
from allauth.account.decorators import secure_admin_login
from django.contrib import admin
from django.contrib.auth.decorators import login_not_required
from django.urls import path
from django.utils.translation import gettext_lazy as _

from users import views

# Admin titles (the defaults say "Django administration").
admin.site.site_header = _("EOCAlert administration")  # the banner on every admin page
admin.site.site_title = _("EOCAlert admin")  # the browser tab, after the page name
admin.site.index_title = _("Site administration")  # the admin home page heading

# The admin signs in through EOCAlert's own sign-in page, so its limits apply there too.
admin.site.login = secure_admin_login(admin.site.login)

urlpatterns = [
    path("", views.home, name="home"),
    path("eoc/", views.eoc, name="eoc"),
    path("ess/", views.ess, name="ess"),
    # django-allauth's sign-in and sign-out only: there's no sign-up, and no
    # other account pages yet. The names are the ones allauth uses.
    path("sign-in/", account_views.login, name="account_login"),
    path("sign-out/", account_views.logout, name="account_logout"),
    # Where allauth sends someone whose access an admin has turned off.
    path(
        "sign-in/turned-off/",
        login_not_required(account_views.account_inactive),
        name="account_inactive",
    ),
    path("admin/", admin.site.urls),
]
