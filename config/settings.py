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


# --- Environment -------------------------------------------------------------

APP_ENV = env("APP_ENV")
if APP_ENV not in ("dev", "stg", "prd"):
    raise ImproperlyConfigured(f"APP_ENV must be dev, stg, or prd (got {APP_ENV!r}).")

DEBUG = APP_ENV == "dev"
SECRET_KEY = env("SECRET_KEY")
ALLOWED_HOSTS = env_list("ALLOWED_HOSTS")
CSRF_TRUSTED_ORIGINS = env_list("CSRF_TRUSTED_ORIGINS")


# --- Applications ------------------------------------------------------------

INSTALLED_APPS = [
    "django.contrib.admin",
    "django.contrib.auth",
    "django.contrib.contenttypes",
    "django.contrib.sessions",
    "django.contrib.messages",
    "django.contrib.staticfiles",
    # EOCAlert apps
    "users",
]

MIDDLEWARE = [
    "django.middleware.security.SecurityMiddleware",
    "whitenoise.middleware.WhiteNoiseMiddleware",  # serves static files
    "django.contrib.sessions.middleware.SessionMiddleware",
    "django.middleware.locale.LocaleMiddleware",  # each operator's language
    "django.middleware.common.CommonMiddleware",
    "django.middleware.csrf.CsrfViewMiddleware",
    "django.contrib.auth.middleware.AuthenticationMiddleware",
    # Every page requires signing in, unless its view is marked login_not_required.
    "django.contrib.auth.middleware.LoginRequiredMiddleware",
    "django.contrib.messages.middleware.MessageMiddleware",
    "django.middleware.clickjacking.XFrameOptionsMiddleware",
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
            ],
        },
    },
]


# --- Users -------------------------------------------------------------------

AUTH_USER_MODEL = "users.User"
LOGIN_URL = "login"
LOGIN_REDIRECT_URL = "home"
LOGOUT_REDIRECT_URL = "login"

# Sign people out two hours after they last used EOCAlert, so nobody can send an alert
# from a laptop or phone left unattended. Each page opened restarts the two hours.
SESSION_COOKIE_AGE = 2 * 60 * 60  # seconds
SESSION_SAVE_EVERY_REQUEST = True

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


# --- Language and time -------------------------------------------------------

# The municipality's default language; each operator can still use their own.
LANGUAGE_CODE = env("LANGUAGE_CODE")
LANGUAGES = [
    ("fr-ca", "Français"),
    ("en-ca", "English"),
]
if LANGUAGE_CODE not in dict(LANGUAGES):
    raise ImproperlyConfigured(
        f"LANGUAGE_CODE must be one of {', '.join(dict(LANGUAGES))} "
        f"(got {LANGUAGE_CODE!r})."
    )
LOCALE_PATHS = [BASE_DIR / "locale"]  # EOCAlert's translation files
USE_I18N = True

TIME_ZONE = env("TIME_ZONE")  # the municipality's zone, e.g. America/Toronto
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


# --- Email (console for now; a real provider comes later) ---------------------

MAILERS = {
    "default": {"BACKEND": "django.core.mail.backends.console.EmailBackend"},
}
