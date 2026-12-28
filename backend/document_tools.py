"""Free, local PDF text extraction for authenticated NEXORA AI users."""
from __future__ import annotations

import io
from fastapi import APIRouter, Depends, File, HTTPException, UploadFile
from pydantic import BaseModel
from pypdf import PdfReader

from auth import UserResponse, get_current_user

router = APIRouter(prefix="/v1/documents", tags=["documents"])
MAX_PDF_BYTES = 10 * 1024 * 1024
MAX_PDF_PAGES = 100
MAX_EXTRACTED_CHARS = 40_000


class PdfExtractResponse(BaseModel):
    filename: str
    page_count: int
    extracted_characters: int
    truncated: bool
    text: str


def extract_pdf_text(data: bytes) -> tuple[int, str, bool]:
    """Extract bounded text locally; never writes the uploaded PDF to disk."""
    if not data:
        raise ValueError("The uploaded PDF is empty.")
    try:
        reader = PdfReader(io.BytesIO(data), strict=True)
        if reader.is_encrypted:
            raise ValueError("Password-protected PDFs are not supported yet.")
        page_count = len(reader.pages)
        if page_count < 1:
            raise ValueError("The PDF contains no pages.")
        if page_count > MAX_PDF_PAGES:
            raise ValueError(f"PDFs are limited to {MAX_PDF_PAGES} pages.")
        chunks: list[str] = []
        total = 0
        truncated = False
        for page in reader.pages:
            page_text = (page.extract_text() or "").strip()
            if not page_text:
                continue
            remaining = MAX_EXTRACTED_CHARS - total
            if remaining <= 0:
                truncated = True
                break
            piece = page_text[:remaining]
            chunks.append(piece)
            total += len(piece)
            if len(page_text) > remaining:
                truncated = True
                break
        return page_count, "\n\n".join(chunks), truncated
    except ValueError:
        raise
    except Exception as exc:
        raise ValueError("The file is not a valid, readable PDF.") from exc


@router.post("/extract", response_model=PdfExtractResponse)
async def extract_pdf(
    file: UploadFile = File(...),
    user: UserResponse = Depends(get_current_user),
):
    del user  # Authentication is required; extracted content is returned only to the caller.
    filename = (file.filename or "document.pdf").strip()[:180]
    if not filename.lower().endswith(".pdf") or file.content_type not in ("application/pdf", "application/octet-stream"):
        raise HTTPException(status_code=415, detail="Please upload a PDF file.")
    data = await file.read(MAX_PDF_BYTES + 1)
    await file.close()
    if len(data) > MAX_PDF_BYTES:
        raise HTTPException(status_code=413, detail="PDF size must not exceed 10 MB.")
    try:
        pages, text, truncated = extract_pdf_text(data)
    except ValueError as exc:
        raise HTTPException(status_code=422, detail=str(exc)) from exc
    return PdfExtractResponse(
        filename=filename,
        page_count=pages,
        extracted_characters=len(text),
        truncated=truncated,
        text=text,
    )
