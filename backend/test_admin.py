import pytest
from fastapi import HTTPException

from admin import require_admin
from auth import UserResponse


def test_only_configured_admin_email_is_allowed():
    admin = UserResponse(id=1, email="sardaraqeel701@gmail.com")
    assert require_admin(admin) == admin


def test_other_users_are_forbidden_from_admin_routes():
    user = UserResponse(id=2, email="regular.user@example.com")
    with pytest.raises(HTTPException) as error:
        require_admin(user)
    assert error.value.status_code == 403
