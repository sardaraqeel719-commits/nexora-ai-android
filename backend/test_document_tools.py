import io

from pypdf import PdfWriter

from document_tools import extract_pdf_text


def _pdf_with_text(text: str) -> bytes:
    writer = PdfWriter()
    page = writer.add_blank_page(width=300, height=300)
    # A blank page is sufficient for testing page-count and invalid input paths.
    output = io.BytesIO()
    writer.write(output)
    return output.getvalue()


def test_extract_pdf_text_counts_pages_and_handles_scanned_blank_page():
    data = _pdf_with_text("unused")
    pages, text, truncated = extract_pdf_text(data)
    assert pages == 1
    assert text == ""
    assert truncated is False


def test_extract_pdf_text_rejects_empty_input():
    try:
        extract_pdf_text(b"")
    except ValueError as exc:
        assert "empty" in str(exc).lower()
    else:
        raise AssertionError("Expected empty PDF input to be rejected")


def test_extract_pdf_text_rejects_non_pdf_input():
    try:
        extract_pdf_text(b"this is not a PDF")
    except ValueError as exc:
        assert "valid" in str(exc).lower()
    else:
        raise AssertionError("Expected invalid PDF input to be rejected")



def test_extract_pdf_text_reports_when_character_limit_truncates(monkeypatch):
    import document_tools

    class FakePage:
        def extract_text(self):
            return "x" * (document_tools.MAX_EXTRACTED_CHARS + 25)

    class FakeReader:
        is_encrypted = False
        pages = [FakePage()]

        def __init__(self, *_args, **_kwargs):
            pass

    monkeypatch.setattr(document_tools, "PdfReader", FakeReader)
    pages, text, truncated = document_tools.extract_pdf_text(b"%PDF-test")

    assert pages == 1
    assert len(text) == document_tools.MAX_EXTRACTED_CHARS
    assert truncated is True



def test_extract_pdf_text_reports_nonempty_pages_after_exact_limit(monkeypatch):
    import document_tools

    class FakePage:
        def __init__(self, value):
            self.value = value

        def extract_text(self):
            return self.value

    class FakeReader:
        is_encrypted = False

        def __init__(self, *_args, **_kwargs):
            self.pages = [
                FakePage("x" * document_tools.MAX_EXTRACTED_CHARS),
                FakePage("additional page text"),
            ]

    monkeypatch.setattr(document_tools, "PdfReader", FakeReader)
    pages, text, truncated = document_tools.extract_pdf_text(b"%PDF-test")

    assert pages == 2
    assert len(text) == document_tools.MAX_EXTRACTED_CHARS
    assert truncated is True
