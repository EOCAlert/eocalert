"""Admin screens for operators and admins."""

from allauth.account.models import EmailAddress
from django import forms
from django.contrib import admin
from django.contrib.auth.admin import UserAdmin as DjangoUserAdmin
from django.contrib.auth.forms import UserChangeForm
from django.utils.translation import gettext_lazy as _

from .models import User


class UserCreationForm(forms.ModelForm):
    """The add-user form. Only model fields, and no password: operators sign in
    with email codes, passkeys, or Entra ID, so each new user gets an unusable
    password."""

    class Meta:
        model = User
        fields = ("email", "name", "is_eoc", "is_ess", "is_staff")

    def save(self, commit: bool = True) -> User:
        user: User = super().save(commit=False)
        user.set_unusable_password()
        if commit:
            user.save()
            self.save_m2m()
        return user


class UserEditForm(UserChangeForm):
    """The edit-user form."""

    class Meta(UserChangeForm.Meta):
        model = User
        fields = "__all__"


@admin.register(User)
class UserAdmin(DjangoUserAdmin):
    form = UserEditForm
    add_form = UserCreationForm

    list_display = (
        "email",
        "name",
        "is_eoc",
        "is_ess",
        "is_staff",
        "is_active",
        "last_login",
    )
    list_filter = ("is_eoc", "is_ess", "is_staff", "is_active")
    search_fields = ("email", "name")
    ordering = ("email",)

    fieldsets = (
        (None, {"fields": ("email", "name", "password")}),
        (_("Roles"), {"fields": ("is_eoc", "is_ess")}),
        (
            _("Access"),
            {
                "fields": (
                    "is_active",
                    "is_staff",
                    "is_superuser",
                    "groups",
                    "user_permissions",
                ),
            },
        ),
        (_("Dates"), {"fields": ("last_login", "date_joined")}),
    )
    add_fieldsets = (
        (
            None,
            {
                "classes": ("wide",),
                "fields": (
                    "email",
                    "name",
                    "is_eoc",
                    "is_ess",
                    "is_staff",
                ),
            },
        ),
    )
    # Django's user add page explains "enter a username and password first";
    # use the standard add page instead, since there is neither.
    add_form_template = None


# allauth's list of email addresses: not used, since each operator's address is on
# the operator. Hidden, so admins don't wonder which list to edit.
admin.site.unregister(EmailAddress)
