"""Free, local PDF text extraction for authenticated NEXORA AI users."""
from __future__ import annotations

import io

from docx import Document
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


class WordExtractResponse(BaseModel):
    filename: str
    extracted_characters: int
    truncated: bool
    text: str


def extract_word_text(data: bytes) -> tuple[str, bool]:
    """Extract readable DOCX paragraphs and tables in memory with a strict output cap."""
    if not data:
        raise ValueError("The uploaded Word document is empty.")
    try:
        document = Document(io.BytesIO(data))
        parts: list[str] = []
        total = 0
        truncated = False

        def append_text(value: str) -> bool:
            nonlocal total, truncated
            value = value.strip()
            if not value:
                return True
            remaining = MAX_EXTRACTED_CHARS - total
            if remaining <= 0:
                truncated = True
                return False
            piece = value[:remaining]
            parts.append(piece)
            total += len(piece)
            if len(value) > remaining:
                truncated = True
                return False
            return True

        for paragraph in document.paragraphs:
            if not append_text(paragraph.text):
                break
        if not truncated:
            for table in document.tables:
                for row in table.rows:
                    if not append_text(" | ".join(cell.text for cell in row.cells)):
                        break
                if truncated:
                    break
        return "\n".join(parts), truncated
    except ValueError:
        raise
    except Exception as exc:
        raise ValueError("The file is not a valid, readable DOCX document.") from exc


@router.post("/extract-word", response_model=WordExtractResponse)
async def extract_word(
    file: UploadFile = File(...),
    user: UserResponse = Depends(get_current_user),
):
    del user
    filename = (file.filename or "document.docx").strip()[:180]
    allowed_types = (
        "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        "application/octet-stream",
        "application/zip",
    )
    if not filename.lower().endswith(".docx") or file.content_type not in allowed_types:
        raise HTTPException(status_code=415, detail="Please upload a .docx Word document.")
    data = await file.read(MAX_PDF_BYTES + 1)
    await file.close()
    if len(data) > MAX_PDF_BYTES:
        raise HTTPException(status_code=413, detail="Document size must not exceed 10 MB.")
    try:
        text, truncated = extract_word_text(data)
    except ValueError as exc:
        raise HTTPException(status_code=422, detail=str(exc)) from exc
    return WordExtractResponse(
        filename=filename,
        extracted_characters=len(text),
        truncated=truncated,
        text=text,
    )
