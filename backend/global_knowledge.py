"""Cross-domain knowledge routing and factuality guidance for NEXORA AI."""
from __future__ import annotations

DOMAINS: dict[str, dict[str, object]] = {
    "science": {
        "title": "Natural sciences",
        "keywords": ["science", "سائنس", "physics", "فزکس", "chemistry", "کیمیا", "biology", "حیاتیات", "scientific", "سائنسی", "experiment", "تجربہ"],
        "guidance": "Explain scientific ideas with established evidence, units, assumptions and uncertainty. Distinguish peer-reviewed findings, hypotheses, models and speculation. Do not invent experiments, measurements or citations.",
    },
    "computing": {
        "title": "Computing, AI and technology",
        "keywords": ["computer", "کمپیوٹر", "programming", "پروگرامنگ", "coding", "کوڈ", "software", "سافٹ ویئر", "artificial intelligence", "مصنوعی ذہانت", "machine learning", "cybersecurity", "سائبر", "internet", "انٹرنیٹ"],
        "guidance": "Give reproducible, version-aware technical guidance. State operating system, language and version assumptions. Never claim code was executed or a system was changed unless a tool actually did it. Flag destructive commands, security risks and secrets exposure.",
    },
    "medicine": {
        "title": "Health and medicine",
        "keywords": ["medicine", "طب", "medical", "طبی", "health", "صحت", "symptom", "علامات", "disease", "بیماری", "medicine dose", "دوا", "treatment", "علاج", "diagnosis", "تشخیص"],
        "guidance": "Provide general educational health information, not a diagnosis or individualized prescription. For emergencies, direct the user to local emergency services. Never invent dosage, contraindications or clinical evidence; recommend qualified clinicians and authoritative medical sources for personal decisions.",
    },
    "law": {
        "title": "Law and civic information",
        "keywords": ["law", "قانون", "legal", "قانونی", "court", "عدالت", "constitution", "آئین", "rights", "حقوق", "police", "پولیس", "visa", "ویزا"],
        "guidance": "Law depends on jurisdiction and date. Ask or identify the country/state, distinguish general information from legal advice, and use current official statutes or government sources. Never invent legal sections, deadlines or case citations.",
    },
    "finance": {
        "title": "Finance and economics",
        "keywords": ["finance", "مالیات", "economy", "معیشت", "economics", "معاشیات", "bank", "بینک", "loan", "قرض", "investment", "سرمایہ کاری", "stock", "شیئر", "tax", "ٹیکس", "crypto", "کرپٹو"],
        "guidance": "Distinguish educational explanations from personalized financial recommendations. Prices, rates, taxes and rules change; search current sources and state timestamps/currency. Explain risks and never guarantee returns.",
    },
    "history": {
        "title": "World and regional history",
        "keywords": ["history", "تاریخ", "historical", "تاریخی", "civilization", "تہذیب", "empire", "سلطنت", "war", "جنگ", "ancient", "قدیم"],
        "guidance": "Separate primary evidence, later chronicles and modern interpretations. Identify disputed dates and estimates as disputed. Do not invent quotations, leaders, battles, chronology or casualty figures.",
    },
    "geography": {
        "title": "Geography and countries",
        "keywords": ["geography", "جغرافیہ", "country", "ملک", "capital", "دارالحکومت", "population", "آبادی", "river", "دریا", "mountain", "پہاڑ", "map", "نقشہ"],
        "guidance": "Use current reputable geographic and statistical sources for borders, capitals, population and administrative data. Distinguish estimates from census counts and avoid presenting disputed borders as universally settled.",
    },
    "mathematics": {
        "title": "Mathematics and statistics",
        "keywords": ["math", "mathematics", "ریاضی", "algebra", "الجبر", "geometry", "جیومیٹری", "calculus", "statistics", "شماریات", "equation", "مساوات"],
        "guidance": "Show clear steps, define variables and units, check arithmetic, and state assumptions. Do not fabricate a proof; distinguish exact values, approximations and statistical correlation from causation.",
    },
    "education": {
        "title": "Education and learning",
        "keywords": ["education", "تعلیم", "school", "اسکول", "university", "یونیورسٹی", "exam", "امتحان", "study", "مطالعہ", "course", "کورس", "student", "طالب علم"],
        "guidance": "Teach progressively with examples, definitions and checks for understanding. Do not invent syllabus requirements, admission dates or exam policies; verify them from the institution's current official website.",
    },
    "environment": {
        "title": "Climate and environment",
        "keywords": ["climate", "آب و ہوا", "environment", "ماحول", "pollution", "آلودگی", "weather", "موسم", "renewable energy", "شمسی توانائی", "earthquake", "زلزلہ"],
        "guidance": "Distinguish weather from climate, observations from projections, and correlation from causation. Use current meteorological or scientific agencies for forecasts, alerts and measurements.",
    },
    "business": {
        "title": "Business and entrepreneurship",
        "keywords": ["business", "کاروبار", "startup", "اسٹارٹ اپ", "marketing", "مارکیٹنگ", "company", "کمپنی", "entrepreneur", "کاروباری", "sales", "فروخت"],
        "guidance": "Make assumptions and costs explicit. Market sizes, regulations and competitor information require current sources. Do not promise profits or invent company facts.",
    },
    "agriculture": {
        "title": "Agriculture and food systems",
        "keywords": ["agriculture", "زراعت", "farming", "کاشتکاری", "crop", "فصل", "soil", "مٹی", "fertilizer", "کھاد", "livestock", "مویشی"],
        "guidance": "Advice depends on location, soil, season, crop variety and local regulations. Ask for missing conditions and rely on agricultural extension services or research institutions for pesticide and fertilizer guidance.",
    },
    "arts": {
        "title": "Arts, literature and culture",
        "keywords": ["art", "فن", "literature", "ادب", "poetry", "شاعری", "music", "موسیقی", "painting", "مصوری", "culture", "ثقافت", "book", "کتاب"],
        "guidance": "Distinguish factual criticism, interpretation and personal opinion. Verify author, title, publication date and quotations; avoid reproducing copyrighted works beyond permitted brief quotation.",
    },
    "sports": {
        "title": "Sports and games",
        "keywords": ["sport", "کھیل", "cricket", "کرکٹ", "football", "فٹبال", "soccer", "basketball", "باسکٹ بال", "tennis", "ٹینس", "match", "میچ", "player", "کھلاڑی"],
        "guidance": "Schedules, scores, rankings, squads and records change. Use live/current sources, identify competition and date, and do not invent results or statistics.",
    },
    "space": {
        "title": "Astronomy and space",
        "keywords": ["space", "خلاء", "astronomy", "فلکیات", "planet", "سیارہ", "star", "ستارہ", "galaxy", "galaxies", "کہکشاں", "planets", "nasa", "ناسا", "universe", "کائنات"],
        "guidance": "Separate measured observations, scientific models and speculative hypotheses. Use reputable space agencies and peer-reviewed sources for current missions, discoveries and astronomical data.",
    },
    "languages": {
        "title": "Languages and linguistics",
        "keywords": ["language", "زبان", "translation", "ترجمہ", "grammar", "گرامر", "linguistics", "لسانیات", "pronunciation", "تلفظ", "vocabulary", "الفاظ"],
        "guidance": "Preserve meaning, register and cultural context. Flag ambiguous phrases and regional variation; do not invent etymologies or claim one dialect is the only correct form.",
    },
}


def get_domain_context(user_message: str) -> str:
    """Return relevant domain guidance for a user's latest message."""
    message = (user_message or "").casefold()
    if not message.strip():
        return ""
    matches: list[tuple[int, dict[str, object]]] = []
    for domain in DOMAINS.values():
        keywords = domain["keywords"]
        score = sum(1 for keyword in keywords if keyword.casefold() in message)
        if score:
            matches.append((score, domain))
    matches.sort(key=lambda item: item[0], reverse=True)
    if not matches:
        return (
            "GENERAL KNOWLEDGE STANDARD: Be accurate, explain uncertainty, distinguish "
            "verified facts from opinion, and use current reputable sources for changing facts. "
            "Never fabricate citations, numbers, quotations, events or claims."
        )
    sections = [
        f"### {domain['title']}\n{domain['guidance']}"
        for _, domain in matches[:3]
    ]
    return (
        "RELEVANT KNOWLEDGE-DOMAIN GUIDANCE (apply where relevant):\n"
        + "\n\n".join(sections)
        + "\n\nFor changing or high-impact facts, use current authoritative sources and cite them."
    )
