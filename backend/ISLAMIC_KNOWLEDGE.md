# NEXORA AI — Islamic Knowledge Library

## Purpose and current scope

The Islamic knowledge module provides topic-specific guidance to the chat model. It is an initial retrieval and answer-quality layer, **not** a complete Islamic encyclopedia, a fatwa service, or a substitute for primary texts and qualified scholarship.

The module currently covers:
- Foundations: Islam, iman, ihsan, tawhid and core beliefs
- Qur'an: text, translation, tafsir and interpretation safeguards
- Qur'anic sciences: revelation, asbab al-nuzul, tajwid and qira'at
- Hadith and Sunnah: collections, grading, isnad, matn and narrator criticism
- Seerah and the Prophets
- Companions, Ahl al-Bayt and the Mothers of the Believers
- Worship: purification, salah, fasting, zakat, hajj and umrah
- Ramadan, Eid, Islamic months and moon-sighting caveats
- Fiqh, legal schools and recognized differences
- Family law, marriage, divorce, mahr, waiting period and child-related issues
- Women, children and social rights
- Ethics, manners, community responsibilities and charity
- Du'a, adhkar, repentance and spiritual development
- Islamic history, civilization, scholarship, art and institutions
- Comparative religion and respectful interfaith explanation
- Contemporary questions in technology, medicine, environment and finance
- Islamic finance, trade, debt, riba, contracts and takaful

## Source policy

Use primary texts and reputable scholarly editions wherever exact religious evidence is needed. Useful starting points for research include:

- Tanzil Quran Project: https://tanzil.net — carefully verified Qur'anic Arabic text.
- Quran.com: https://quran.com — Qur'anic text, translations and recitation tools.
- Altafsir: https://www.altafsir.com — a broad collection of classical and modern tafsir resources.
- Sunnah.com: https://sunnah.com — searchable hadith collections; verify edition-specific numbering and grading.
- Harvard Library Islamic Law Guide: https://guides.library.harvard.edu/islamiclaw — library research guide to Qur'an, hadith and Islamic law sources.
- National University of Singapore Islamic Law Guide: https://libguides.nus.edu.sg/islamiclaw/Primary — primary-source and bibliography guide.
- Quranic Arabic Corpus: https://corpus.quran.com — linguistic and grammatical study aid.

These are research starting points, not blanket endorsements of every translation, interpretation, grading, or opinion hosted by a site. The assistant must identify the actual translator, commentator, hadith scholar, school, or source where possible.

## Mandatory answer safeguards

1. Never invent Qur'anic Arabic, verse references, hadith wording, chains, grades, book/page numbers, quotations, or scholarly attributions.
2. Distinguish Qur'anic text, translation of meaning, tafsir, hadith, fiqh opinion, historical report, and cultural custom.
3. Cite surah and ayah only when verified. A translation must be labelled as a translation and its translator identified when known.
4. For hadith, give collection and exact numbering only when checked; numbering varies across editions. Report grading with the scholar/source and acknowledge material disagreement.
5. Do not treat all narrations in a single collection or all online search results as having identical status.
6. Present recognized legal-school differences accurately and respectfully. Never claim consensus without evidence.
7. Do not issue a binding personal fatwa. For divorce, marriage, inheritance, medical, financial, or legal matters, explain which facts are missing and refer to a qualified local scholar or professional.
8. Distinguish established religious teaching from weak reports, popular stories, disputed historical accounts and modern opinions.
9. Do not demean or declare whole communities outside Islam. Explain differences without sectarian abuse.
10. If a reliable source cannot be verified, say so and do not guess.

## Engineering notes

- Topic guidance is selected by `get_islamic_context()` in `islamic_knowledge.py`.
- The chat endpoint adds the relevant context for the latest user message.
- The content is intentionally concise and should be expanded with reviewed, attributed source records over time.
- Do not copy entire copyrighted translations, tafsir works, or modern books into the repository without checking their licences and permissions.
- Keep tests in `test_islamic_knowledge.py`; add a regression test whenever a topic or matching rule changes.
- A future production-grade library should use a curated, versioned dataset with source metadata (work, author, edition, volume, page/number, language, licence, and review status) and retrieval that returns citations alongside each excerpt.
