from types import SimpleNamespace

import pytest

import firestore_store


def test_firestore_is_disabled_by_default(monkeypatch):
    monkeypatch.delenv("FIREBASE_USE_FIRESTORE", raising=False)
    assert firestore_store.firestore_enabled() is False
    assert firestore_store.get_firestore_client() is None


@pytest.mark.parametrize("value", ["1", "true", "TRUE", "yes"])
def test_firestore_can_be_enabled_explicitly(monkeypatch, value):
    monkeypatch.setenv("FIREBASE_USE_FIRESTORE", value)
    assert firestore_store.firestore_enabled() is True


def test_firestore_credentials_json_must_be_valid(monkeypatch):
    firestore_store.get_firestore_client.cache_clear()
    firestore_store.get_firebase_app.cache_clear()
    monkeypatch.setenv("FIREBASE_USE_FIRESTORE", "true")
    monkeypatch.setenv("FIREBASE_SERVICE_ACCOUNT_JSON", "{not-json")
    with pytest.raises(RuntimeError, match="valid JSON"):
        firestore_store.get_firestore_client()
    firestore_store.get_firestore_client.cache_clear()
    firestore_store.get_firebase_app.cache_clear()


def test_conversation_collection_is_scoped_to_authenticated_user(monkeypatch):
    calls = []

    class FakeDocument:
        def __init__(self, document_id):
            self.document_id = document_id

        def collection(self, name):
            calls.append(("subcollection", self.document_id, name))
            return FakeCollection()

    class FakeCollection:
        def order_by(self, field, direction):
            calls.append(("order_by", field, direction))
            return self

        def stream(self):
            return [SimpleNamespace(to_dict=lambda: {"id": "c1"})]

    class FakeClient:
        def collection(self, name):
            calls.append(("root_collection", name))
            return self

        def document(self, document_id):
            calls.append(("user_document", document_id))
            return FakeDocument(document_id)

    monkeypatch.setenv("FIREBASE_USE_FIRESTORE", "true")
    monkeypatch.setattr(firestore_store, "get_firestore_client", lambda: FakeClient())

    result = firestore_store.list_user_conversations(42)

    assert result == [{"id": "c1"}]
    assert ("root_collection", "users") in calls
    assert ("user_document", "42") in calls
    assert ("subcollection", "42", "conversations") in calls
