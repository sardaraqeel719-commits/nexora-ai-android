from islamic_knowledge import ISLAMIC_TOPICS, get_islamic_context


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
    assert "غیرجانبداری" in context or "scholarly disagreement" in context


def test_unrelated_question_gets_no_islamic_context():
    assert get_islamic_context("What is the weather today?") == ""


def test_new_topics_are_available():
    expected = {
        "quran_sciences", "hadith_sciences", "companions", "ramadan_eid",
        "family", "women_children", "spirituality", "civilization",
        "comparative_religion", "contemporary",
    }
    assert expected.issubset(ISLAMIC_TOPICS.keys())


def test_tajweed_question_gets_quran_sciences():
    context = get_islamic_context("تجوید کے بنیادی قواعد سمجھائیں")
    assert "علوم القرآن" in context
    assert "مخارج" in context


def test_hadith_authentication_question_gets_hadith_sciences():
    context = get_islamic_context("جرح و تعدیل اور سند کیا ہے؟")
    assert "علومِ حدیث" in context
    assert "راویوں" in context


def test_ramadan_question_gets_ramadan_guidance():
    context = get_islamic_context("رمضان اور شب قدر کے فضائل بتائیں")
    assert "رمضان، روزہ" in context
    assert "رؤیتِ ہلال" in context


def test_family_question_gets_legal_caution():
    context = get_islamic_context("طلاق اور عدت کے شرعی مسائل")
    assert "نکاح، مہر" in context
    assert "حتمی فتویٰ" in context


def test_context_never_claims_to_be_complete_library():
    context = get_islamic_context("قرآن کی تفسیر")
    assert "Never fabricate" in context
    assert "not a complete source text" in context
