import pytest
from fastapi import HTTPException

from admin import FeedbackRequest, ReportRequest, require_admin
from pydantic import ValidationError
from auth import UserResponse


def test_only_configured_admin_email_is_allowed():
    admin = UserResponse(id=1, email="sardaraqeel701@gmail.com")
    assert require_admin(admin) == admin


def test_other_users_are_forbidden_from_admin_routes():
    user = UserResponse(id=2, email="regular.user@example.com")
    with pytest.raises(HTTPException) as error:
        require_admin(user)
    assert error.value.status_code == 403



def test_feedback_accepts_only_like_or_dislike():
    assert FeedbackRequest(rating="like", response="Useful answer").rating == "like"
    assert FeedbackRequest(rating="dislike", response="Incorrect answer").rating == "dislike"
    with pytest.raises(ValidationError):
        FeedbackRequest(rating="neutral", response="Answer")


def test_report_requires_nonempty_response():
    assert ReportRequest(response="Problematic answer").response == "Problematic answer"
    with pytest.raises(ValidationError):
        ReportRequest(response="")
