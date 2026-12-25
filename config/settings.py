"""EOCAlert settings.

Everything that differs between environments comes from environment variables:
a .env file locally, and the hosting platform's settings in stg and prd. A
missing or invalid value stops Django at startup with a clear message.
"""

import os
from pathlib import Path

from django.core.exceptions import ImproperlyConfigured

BASE_DIR = Path(__file__).resolve().parent.parent


def env(name: str) -> str:
    """Return a required environment variable, or stop with a clear message."""
    value = os.environ.get(name, "").strip()
    if not value:
        raise ImproperlyConfigured(f"Missing required environment variable {name}.")
    return value


def env_list(name: str) -> list[str]:
    """Return a comma-separated environment variable as a list (empty if unset)."""
    return [
        item.strip() for item in os.environ.get(name, "").split(",") if item.strip()
    ]


def env_count(name: str, default: str = "") -> int:
    """Return an environment variable as a whole number, or stop with a clear message."""
    value = os.environ.get(name, "").strip() or default
    if not (value.isascii() and value.isdigit()):
        raise ImproperlyConfigured(
            f"{name} must be set to a whole number, 0 or more (got {value!r})."
        )
    return int(value)


# --- Environment -------------------------------------------------------------

APP_ENV = env("APP_ENV")
if APP_ENV not in ("dev", "stg", "prd"):
    raise ImproperlyConfigured(f"APP_ENV must be dev, stg, or prd (got {APP_ENV!r}).")

DEBUG = APP_ENV == "dev"
SECRET_KEY = env("SECRET_KEY")
ALLOWED_HOSTS = env_list("ALLOWED_HOSTS")
if not DEBUG and not ALLOWED_HOSTS:
    # Otherwise every page would answer 400, with nothing saying why.
    raise ImproperlyConfigured("Set ALLOWED_HOSTS: the names this site answers to.")
CSRF_TRUSTED_ORIGINS = env_list("CSRF_TRUSTED_ORIGINS")

# How many proxies in front of EOCAlert add the visitor's address to
# X-Forwarded-For: 0 locally, 1 on Cloud Run and Azure Container Apps, 2 behind
# Google's load balancer (deploy.sh and load_balancer.sh set it). Sign-in
# limits per address need it. Too high, and visitors can fake their address; too
# low, and they all share one limit. So stg and prd must set it.
ALLAUTH_TRUSTED_PROXY_COUNT = env_count(
    "TRUSTED_PROXY_COUNT", default="0" if DEBUG else ""
)

# HTTPS, in stg and prd. The cloud's proxy handles the encryption and tells
# Django with X-Forwarded-Proto, so pages and links know they're https. Cookies,
# including the sign-in, are only ever sent over https, and plain http is sent
# to https. Browsers are told to keep using https for this address for a year
# (HSTS), but not for other addresses under the same domain. Browsers only
# accept it over working https, and it covers only this address, so there's
# no need to start shorter.
if not DEBUG:
    SECURE_PROXY_SSL_HEADER = ("HTTP_X_FORWARDED_PROTO", "https")
    SECURE_SSL_REDIRECT = True
    SESSION_COOKIE_SECURE = True
    CSRF_COOKIE_SECURE = True
    LANGUAGE_COOKIE_SECURE = True
    SECURE_HSTS_SECONDS = 31536000  # a year
    # Not for every address under the domain (W005), nor on browsers' built-in
    # https-only list (W021): the domain may hold other sites EOCAlert doesn't run.
    SILENCED_SYSTEM_CHECKS = ["security.W005", "security.W021"]


# --- Applications ------------------------------------------------------------

INSTALLED_APPS = [
    "django.contrib.admin",
    "django.contrib.auth",
    "django.contrib.contenttypes",
    "django.contrib.sessions",
    "django.contrib.messages",
    "django.contrib.staticfiles",
    # Signing in (django-allauth)
    "allauth",
    "allauth.account",
    # EOCAlert apps
    "users",
]

MIDDLEWARE = [
    "django.middleware.security.SecurityMiddleware",
    "whitenoise.middleware.WhiteNoiseMiddleware",  # serves static files
    # Before everything that uses the database.
    "config.database_down.database_down_middleware",
    "django.contrib.sessions.middleware.SessionMiddleware",
    "django.middleware.locale.LocaleMiddleware",  # each operator's language
    "django.middleware.common.CommonMiddleware",
    "django.middleware.csrf.CsrfViewMiddleware",
    "django.contrib.auth.middleware.AuthenticationMiddleware",
    # Every page requires signing in, unless its view is marked login_not_required.
    "django.contrib.auth.middleware.LoginRequiredMiddleware",
    "django.contrib.messages.middleware.MessageMiddleware",
    "django.middleware.clickjacking.XFrameOptionsMiddleware",
    "allauth.account.middleware.AccountMiddleware",
]

ROOT_URLCONF = "config.urls"
WSGI_APPLICATION = "config.wsgi.application"

TEMPLATES = [
    {
        "BACKEND": "django.template.backends.django.DjangoTemplates",
        "DIRS": [BASE_DIR / "templates"],
        "APP_DIRS": True,
        "OPTIONS": {
            "context_processors": [
                "django.template.context_processors.request",
                "django.contrib.auth.context_processors.auth",
                "django.contrib.messages.context_processors.messages",
                "config.native_app.native_app",  # the phone app, if any
                "config.build_id.build_id",  # which build is running
            ],
        },
    },
]


# --- Users -------------------------------------------------------------------

AUTH_USER_MODEL = "users.User"
LOGIN_URL = "account_login"
LOGIN_REDIRECT_URL = "home"
LOGOUT_REDIRECT_URL = "account_login"

# Sign people out two hours after they last used EOCAlert, so nobody can send an alert
# from a laptop or phone left unattended. Each page opened restarts the two hours.
SESSION_COOKIE_AGE = 2 * 60 * 60  # seconds
SESSION_SAVE_EVERY_REQUEST = True

# Signing in, with django-allauth: by email address, never a username.
AUTHENTICATION_BACKENDS = ["allauth.account.auth_backends.AuthenticationBackend"]
ACCOUNT_ADAPTER = "users.adapter.AccountAdapter"
ACCOUNT_LOGIN_METHODS = {"email"}
ACCOUNT_USER_MODEL_USERNAME_FIELD = None
# Nobody signs up: admins add operators in the admin screens.
ACCOUNT_SIGNUP_ENABLED = False
ACCOUNT_SIGNUP_FIELDS = ["email*", "password1*"]
ACCOUNT_EMAIL_VERIFICATION = "none"
# No "Remember me" box: everyone gets the two hours above.
ACCOUNT_SESSION_REMEMBER = True
# Limits on failed sign-ins (allauth's defaults, written out): 10 a minute from one
# address, and 5 in 5 minutes for one email address, whoever tries. Kept in the
# cache below, so every server sees the same counts.
ACCOUNT_RATE_LIMITS = {
    "login": "30/m/ip",
    "login_failed": "10/m/ip,5/300s/key",
}

# Only the first superuser has a password; these rules apply to it.
AUTH_PASSWORD_VALIDATORS = [
    {
        "NAME": "django.contrib.auth.password_validation.UserAttributeSimilarityValidator"
    },
    {"NAME": "django.contrib.auth.password_validation.MinimumLengthValidator"},
    {"NAME": "django.contrib.auth.password_validation.CommonPasswordValidator"},
    {"NAME": "django.contrib.auth.password_validation.NumericPasswordValidator"},
]


# --- Database: Postgres only -------------------------------------------------

DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": env("DATABASE_NAME"),
        "USER": env("DATABASE_USER"),
        "PASSWORD": env("DATABASE_PASSWORD"),
        "HOST": env("DATABASE_HOST"),  # Neon: the direct host, not the pooler
        "PORT": os.environ.get("DATABASE_PORT", "5432"),
        "CONN_MAX_AGE": 600,  # reuse connections instead of reconnecting per request
        "CONN_HEALTH_CHECKS": True,  # Neon suspends idle databases; recheck reused ones
        # TLS is required unless turned off, as for the local database (scripts/db.sh).
        "OPTIONS": {"sslmode": os.environ.get("DATABASE_SSLMODE", "require")},
    }
}


# --- Cache: a table in the database ------------------------------------------

# Holds the sign-in limits, shared by every server and kept across restarts.
# The table is created by migrate (users/migrations/0002_cache_table.py).
CACHES = {
    "default": {
        "BACKEND": "django.core.cache.backends.db.DatabaseCache",
        "LOCATION": "django_cache",
        # Room for a burst of sign-in attempts; old entries expire on their own.
        "OPTIONS": {"MAX_ENTRIES": 100_000},
    }
}


# --- Language and time -------------------------------------------------------

# The language EOCAlert falls back to: for a browser asking for one it doesn't
# offer, and for work outside a web page (commands, emails). Fixed for now, like
# TIME_ZONE: both will move to the municipality's own record in the database.
LANGUAGE_CODE = "en-ca"
LANGUAGES = [
    ("fr-ca", "Français"),
    ("en-ca", "English"),
]
LOCALE_PATHS = [BASE_DIR / "locale"]  # EOCAlert's translation files
USE_I18N = True

TIME_ZONE = "America/Toronto"  # Eastern time, which includes Montréal; fixed for now
USE_TZ = True  # store UTC in the database; show local time


# --- Static files (served by WhiteNoise) -------------------------------------

STATIC_URL = "static/"
STATIC_ROOT = BASE_DIR / "staticfiles"
STATICFILES_DIRS = [BASE_DIR / "static"]  # the Docker build adds css/app.css
STORAGES = {
    "default": {"BACKEND": "django.core.files.storage.FileSystemStorage"},
    "staticfiles": {
        "BACKEND": "whitenoise.storage.CompressedManifestStaticFilesStorage"
    },
}
# Written by the Docker build (config/build_id.py); there's none with runserver.
BUILD_ID_FILE = STATIC_ROOT / "build_id.txt"
BUILD_ID = BUILD_ID_FILE.read_text().strip() if BUILD_ID_FILE.exists() else ""


# --- Email (console for now; a real provider comes later) ---------------------

MAILERS = {
    "default": {"BACKEND": "django.core.mail.backends.console.EmailBackend"},
}
