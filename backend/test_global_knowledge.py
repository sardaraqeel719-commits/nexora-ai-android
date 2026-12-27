from global_knowledge import DOMAINS, get_domain_context


def test_science_question_gets_scientific_guidance():
    context = get_domain_context("Explain the latest physics discovery")
    assert "Natural sciences" in context
    assert "peer-reviewed" in context


def test_medical_question_gets_health_safety_guidance():
    context = get_domain_context("اس بیماری کی دوا اور علاج کیا ہے؟")
    assert "Health and medicine" in context
    assert "diagnosis" in context


def test_law_question_mentions_jurisdiction():
    context = get_domain_context("پاکستان کا قانون اور عدالت")
    assert "Law and civic information" in context
    assert "jurisdiction" in context


def test_space_question_gets_astronomy_guidance():
    context = get_domain_context("Tell me about galaxies and planets")
    assert "Astronomy and space" in context


def test_unmatched_question_gets_general_accuracy_rules():
    context = get_domain_context("Explain an unusual topic")
    assert "GENERAL KNOWLEDGE STANDARD" in context
    assert "Never fabricate citations" in context


def test_domain_catalog_covers_multiple_knowledge_areas():
    assert len(DOMAINS) >= 15
    assert {"science", "computing", "medicine", "law", "finance", "history", "space"}.issubset(DOMAINS)
