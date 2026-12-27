# NEXORA AI — General Knowledge System

NEXORA AI combines a general-purpose language model, topic-specific guidance, and live public-web search. The codebase includes routing guidance for natural sciences, computing and AI, medicine, law, finance, history, geography, mathematics, education, climate, business, agriculture, arts, sports, astronomy and languages. The separate Islamic knowledge module handles Islamic topics and source-specific safeguards.

The domain router is in `global_knowledge.py`; the Islamic router is in `islamic_knowledge.py`; public-web search is in `web_search.py`. `main.py` combines relevant guidance with the user's latest message and adds live search excerpts when automatic search is enabled.

This is not a literal copy of all human knowledge or every website. It is a retrieval-based assistant that can look up public information on demand. Search results may be incomplete, blocked, outdated or wrong. For important claims, compare authoritative sources and clearly state uncertainty. Medical, legal and financial topics require extra caution and qualified professional advice for personal decisions.

Future development should add protected webpage extraction, citations in the Flutter UI, specialist datasets, more search verticals, caching, quotas, monitoring and user controls for web search.
