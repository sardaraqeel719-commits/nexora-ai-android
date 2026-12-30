import pytest
from fastapi import HTTPException

from admin import FeedbackRequest, ReportRequest, _send_fcm_batches, require_admin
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
    assert FeedbackRequest(rating="like").rating == "like"
    assert FeedbackRequest(rating="dislike").rating == "dislike"
    with pytest.raises(ValidationError):
        FeedbackRequest(rating="neutral")


def test_report_requires_nonempty_response():
    assert ReportRequest(response="Problematic answer").response == "Problematic answer"
    with pytest.raises(ValidationError):
        ReportRequest(response="")


def test_fcm_send_reports_no_registered_devices_without_claiming_success():
    result = _send_fcm_batches([], "Hello", "Test message", "admin_broadcast")
    assert result == {
        "status": "no_registered_devices",
        "devices": 0,
        "sent": 0,
        "failed": 0,
    }



def test_fcm_batch_reports_provider_error_codes(monkeypatch):
    import admin

    class FakeResponse:
        success = False
        exception = type("FakeSenderMismatch", (Exception,), {"code": "SENDER_ID_MISMATCH"})()

    class FakeResult:
        success_count = 0
        failure_count = 1
        responses = [FakeResponse()]

    monkeypatch.setattr(admin.messaging, "send_each_for_multicast", lambda message: FakeResult())
    result = _send_fcm_batches([(None, "test-device-token")], "Hello", "Test", "admin_broadcast")
    assert result["sent"] == 0
    assert result["failed"] == 1
    assert result["failure_reasons"] == {"SENDER_ID_MISMATCH": 1}



def test_fcm_not_found_token_is_removed_from_registry(monkeypatch):
    import admin

    class FakeReference:
        deleted = False

        def delete(self):
            self.deleted = True

    reference = FakeReference()

    class FakeNotFound(Exception):
        code = "NOT_FOUND"

    class FakeResponse:
        success = False
        exception = FakeNotFound("Requested entity was not found.")

    class FakeResult:
        success_count = 0
        failure_count = 1
        responses = [FakeResponse()]

    monkeypatch.setattr(admin.messaging, "send_each_for_multicast", lambda message: FakeResult())
    result = _send_fcm_batches([(reference, "expired-device-token")], "Hello", "Test", "admin_broadcast")

    assert result["sent"] == 0
    assert result["failed"] == 1
    assert result["stale_tokens_removed"] == 1
    assert result["failure_reasons"] == {"NOT_FOUND": 1}
    assert reference.deleted is True
