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
    pages, text = extract_pdf_text(data)
    assert pages == 1
    assert text == ""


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
