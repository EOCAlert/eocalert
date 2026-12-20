"""The custom user model: EOCAlert's operators and admins."""

import uuid
from typing import Any, ClassVar

from django.contrib.auth.models import AbstractUser, BaseUserManager
from django.db import models
from django.db.models.functions import Lower
from django.utils.translation import gettext_lazy as _


class UserManager(BaseUserManager["User"]):
    """Creates users by email. There is no username."""

    use_in_migrations = True

    @classmethod
    def normalize_email(cls, email: str | None) -> str:
        # Store the whole address in lowercase (Django lowercases only the domain):
        # sign-in looks addresses up in lowercase. Also used by the admin's forms.
        return super().normalize_email(email).lower()

    def _create_user(
        self, email: str, password: str | None, **extra_fields: Any
    ) -> User:
        if not email:
            raise ValueError("Users must have an email address.")
        user = self.model(email=self.normalize_email(email), **extra_fields)
        # No password gives an unusable one. Operators sign in with email codes,
        # passkeys, or Entra ID; only the first superuser needs a password.
        user.set_password(password)
        user.save(using=self._db)
        return user

    def create_user(
        self, email: str, password: str | None = None, **extra_fields: Any
    ) -> User:
        extra_fields.setdefault("is_staff", False)
        extra_fields.setdefault("is_superuser", False)
        return self._create_user(email, password, **extra_fields)

    def create_superuser(
        self, email: str, password: str | None = None, **extra_fields: Any
    ) -> User:
        extra_fields.setdefault("is_staff", True)
        extra_fields.setdefault("is_superuser", True)
        if (
            extra_fields["is_staff"] is not True
            or extra_fields["is_superuser"] is not True
        ):
            raise ValueError(
                "A superuser must have is_staff=True and is_superuser=True."
            )
        return self._create_user(email, password, **extra_fields)


class User(AbstractUser):
    """An operator or admin: the few people who sign in to EOCAlert."""

    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    email = models.EmailField(_("email address"), unique=True)
    name = models.CharField(_("name"), max_length=255)

    # Removed from AbstractUser: sign-in is by email, and one name field.
    username = None
    first_name = None
    last_name = None

    is_eoc = models.BooleanField(
        _("EOC operator"), default=False, help_text=_("May run EOC emergencies.")
    )
    is_ess = models.BooleanField(
        _("ESS operator"), default=False, help_text=_("May run ESS emergencies.")
    )
    is_staff = models.BooleanField(
        _("admin access"),
        default=False,
        help_text=_("Can manage users, the roster, and devices in the admin screens."),
    )

    USERNAME_FIELD = "email"
    # Asked for by createsuperuser. Django declares this as a plain list.
    REQUIRED_FIELDS = ["name"]  # noqa: RUF012

    # django-types declares AbstractUser.objects as Django's username-based
    # UserManager; ours creates users by email, so the types differ on purpose.
    objects: ClassVar[UserManager] = UserManager()  # ty: ignore[incompatible-attribute-override]

    class Meta:
        # Admin screens say "operator", so municipal admins don't confuse the
        # people who sign in with the recipients EOCAlert contacts.
        verbose_name = _("operator")
        verbose_name_plural = _("operators")
        ordering = ("email",)
        constraints = (
            # Jane@Municipality.ca and jane@municipality.ca are the same person.
            models.UniqueConstraint(Lower("email"), name="users_user_email_ci_unique"),
        )

    def __str__(self) -> str:
        return self.email

    def get_full_name(self) -> str:
        return self.name

    def get_short_name(self) -> str:
        return self.name
