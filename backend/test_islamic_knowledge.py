from islamic_knowledge import get_islamic_context


def test_islamic_question_gets_relevant_context():
    context = get_islamic_context("اسلام کے پانچ ارکان کون سے ہیں؟")
    assert "ارکانِ اسلام پانچ ہیں" in context
    assert "ارکانِ ایمان" in context


def test_quran_question_gets_quran_guidance():
    context = get_islamic_context("قرآن کی تفسیر اور ترجمہ میں کیا فرق ہے؟")
    assert "تلاوت، ترجمہ اور تفسیر الگ چیزیں ہیں" in context
    assert "سورہ نمبر اور آیت نمبر" in context


def test_fiqh_question_warns_about_valid_differences():
    context = get_islamic_context("حنفی اور شافعی فقہ میں اختلاف")
    assert "فقہی مذاہب" in context
    assert "غیرجانبداری" in context


def test_unrelated_question_gets_no_islamic_context():
    assert get_islamic_context("What is the weather today?") == ""
