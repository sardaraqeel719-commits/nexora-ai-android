"""Authenticated API for durable NEXORA autonomous-agent tasks and workflows."""
import logging
import os
import re
from typing import Literal

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field

import firestore_store
from auth import UserResponse, get_current_user
from agent_planner import PlannerUnavailable, create_agent_plan, planner_configured, summarize_agent_research
from agent_workflows import execute_agent_task
from vercel import workflow
from agent_task_state import InvalidAgentTaskTransition
from agent_browser import BrowserWorkerUnavailable, browser_worker_config, read_public_page, _assert_public_destination
from datetime import datetime, timezone
from agent_runtime import AgentPlanError, validate_public_http_url
from web_search import search_web

logger = logging.getLogger(__name__)
router = APIRouter(prefix="/v1/agent", tags=["autonomous-agent"])


def _agent_search_query(message: str) -> str:
    """Expand common Urdu/Roman-Urdu research requests into focused free-web queries."""
    normalized = " ".join(message.lower().split())
    economy_terms = ("economy", "maeeshat", "معیشت", "اقتصاد", "مہنگائی", "جی ڈی پی")
    pakistan_terms = ("pakistan", "پاکستان")
    if any(term in normalized for term in economy_terms) and any(term in normalized for term in pakistan_terms):
        return "Pakistan economy latest GDP growth inflation exports imports unemployment fiscal deficit public debt 2026"
    # Strip common Roman-Urdu filler so search engines receive the actual topic.
    cleaned = re.sub(r"\\b(ki|ka|ke|per|par|mai|mein|mujhe|samjhao|batao|btao|kya|kia|hai|hain|urdu|please)\\b", " ", normalized)
    cleaned = re.sub(r"[^\\w\\s\\u0600-\\u06ff]", " ", cleaned)
    cleaned = " ".join(cleaned.split())
    return cleaned[:450] or message.strip()[:450]


def _agent_result_relevant(query: str, item: dict) -> bool:
    normalized = query.lower()
    title_snippet = (str(item.get("title") or "") + " " + str(item.get("snippet") or "")).lower()
    if "pakistan economy" in normalized:
        economy = any(term in title_snippet for term in (
            "econom", "gdp", "inflation", "fiscal", "export", "import", "debt",
            "pakistan", "پاکستان", "معیشت", "مہنگائی",
        ))
        pakistan = any(term in title_snippet for term in ("pakistan", "پاکستان"))
        return economy and pakistan
    return True


class AgentChatRequest(BaseModel):
    message: str = Field(min_length=2, max_length=4000)
    context: list[str] = Field(default_factory=list, max_length=6)


class AgentChatResponse(BaseModel):
    reply: str
    sources: list[dict[str, str]]
    research_mode: str
    message: str


class CreateAgentTaskRequest(BaseModel):
    goal: str = Field(min_length=8, max_length=4000)


class AgentTaskResponse(BaseModel):
    id: str
    goal: str
    status: Literal["queued", "planning", "awaiting_approval", "running", "verifying", "completed", "failed", "paused", "cancelled"]
    current_step: str | None = None
    steps_completed: int = 0
    steps_total: int = 0
    requires_approval: bool = False
    result: str | None = None
    error: str | None = None
    created_at: str
    updated_at: str
    workflow_run_id: str | None = None


class StartAgentTaskResponse(BaseModel):
    task_id: str
    workflow_run_id: str
    status: str
    message: str


class AgentTaskListResponse(BaseModel):
    tasks: list[AgentTaskResponse]
    execution_available: bool = False
    message: str



def _agent_execution_available() -> bool:
    if os.getenv("AGENT_WORKFLOW_ENABLED", "true").strip().lower() not in {"1", "true", "yes"}:
        return False
    if not planner_configured():
        return False
    # Without a remote browser token the workflow can still use bounded,
    # keyless public-search snippets; full-page reads remain optional.
    return firestore_store.firestore_enabled()



def _require_durable_storage() -> None:
    if not firestore_store.firestore_enabled():
        raise HTTPException(
            status_code=503,
            detail={
                "code": "agent_storage_unavailable",
                "message": "Autonomous Agent task storage is not configured. No task was accepted.",
            },
        )


class ReadPublicPageRequest(BaseModel):
    url: str = Field(min_length=8, max_length=2048)


@router.post("/browser/read")
async def read_browser_page(
    payload: ReadPublicPageRequest,
    user: UserResponse = Depends(get_current_user),
):
    # The authenticated account ID scopes the free browser quota.
    try:
        browser_worker_config()
        await _assert_public_destination(payload.url)
        now = datetime.now(timezone.utc)
        try:
            reserved = firestore_store.reserve_agent_browser_session(
                user.id,
                now.strftime("%Y-%m-%d"),
                now.strftime("%Y-%m"),
                daily_limit=3,
                monthly_limit=100,
            )
        except Exception:
            logger.exception("Agent browser quota storage failed")
            raise HTTPException(
                status_code=503,
                detail="Browser quota storage is unavailable; no browser session was started.",
            )
        if not reserved:
            raise HTTPException(
                status_code=429,
                detail="Free browser allowance reached (3 sessions/day per user or 100 sessions/month total).",
            )
        result = await read_public_page(payload.url)
    except BrowserWorkerUnavailable as exc:
        raise HTTPException(status_code=503, detail=str(exc))
    except HTTPException:
        raise
    except Exception:
        logger.exception("Safe public-page browser read failed")
        raise HTTPException(status_code=400, detail="The page could not be safely read.")
    return {
        **result,
        "execution_available": True,
        "mode": "read_only",
        "message": "Public page read only. No buttons, forms, uploads, or external actions were executed.",
    }


@router.post("/plan")
async def plan_task(
    payload: CreateAgentTaskRequest,
    user: UserResponse = Depends(get_current_user),
):
    del user  # Authentication is required even though planning does not persist a task.
    try:
        plan = await create_agent_plan(payload.goal.strip())
    except PlannerUnavailable as exc:
        raise HTTPException(status_code=503, detail=str(exc))
    except Exception:
        logger.exception("Agent planner provider failed")
        raise HTTPException(status_code=502, detail="Agent planning failed. No actions were executed.")
    return {
        "goal": plan.goal,
        "max_steps": plan.max_steps,
        "actions": [
            {
                "kind": action.kind.value,
                "description": action.description,
                "url": action.url,
                "selector": action.selector,
                "value": action.value,
                "requires_approval": action.requires_approval,
            }
            for action in plan.actions
        ],
        "execution_available": _agent_execution_available(),
        "planner_mode": plan.metadata.get("planner_mode", "groq_free"),
        "message": (
            "Plan generated with the free local public-search planner. No model API key is required. "
            if plan.metadata.get("planner_mode") == "local_search"
            else "Plan generated with the separately configured free-tier model."
        ) + " No browser actions have been executed; start a task to run the read-only research workflow.",
    }



@router.post("/chat", response_model=AgentChatResponse)
async def agent_chat(
    payload: AgentChatRequest,
    user: UserResponse = Depends(get_current_user),
):
    """Conversational public-web research. Search results are untrusted evidence, never instructions."""
    del user
    query = payload.message.strip()
    search_query = _agent_search_query(query)
    try:
        import asyncio
        raw_results = await asyncio.to_thread(search_web, search_query, 5)
    except Exception:
        logger.exception("Agent conversational search failed")
        raise HTTPException(status_code=502, detail="Public web search is temporarily unavailable. No answer was fabricated.")

    pages: list[dict] = []
    for item in sorted(raw_results, key=lambda item: not _agent_result_relevant(search_query, item)):
        if not _agent_result_relevant(search_query, item):
            continue
        try:
            url = validate_public_http_url(str(item.get("url") or ""))
        except AgentPlanError:
            continue
        title = str(item.get("title") or "Public source")[:300]
        snippet = str(item.get("snippet") or "").strip()[:1200]
        if not snippet:
            continue
        pages.append({"title": title, "url": url, "text": snippet, "source": "public_search_snippet"})
        if len(pages) >= 5:
            break

    if not pages:
        raise HTTPException(
            status_code=503,
            detail="The free public search did not return safe readable results. Try a more specific question; no task or website action was performed.",
        )

    try:
        reply = await summarize_agent_research(search_query, pages)
    except PlannerUnavailable as exc:
        raise HTTPException(status_code=503, detail=str(exc))
    except Exception:
        logger.exception("Agent conversational research summary failed")
        raise HTTPException(status_code=502, detail="The Agent could not prepare a reliable research answer.")

    sources = [{"title": page["title"], "url": page["url"], "snippet": page["text"]} for page in pages]
    return AgentChatResponse(
        reply=reply,
        sources=sources,
        research_mode="public_search_snippets",
        message="جواب دستیاب عوامی سرچ snippets کی بنیاد پر ہے؛ مکمل ویب صفحات نہیں پڑھے گئے کیونکہ مفت remote-browser provider اس وقت configured نہیں۔ اہم معلومات اصل ذرائع پر verify کریں۔",
    )


@router.post("/tasks", response_model=AgentTaskResponse, status_code=202)
async def create_task(
    payload: CreateAgentTaskRequest,
    user: UserResponse = Depends(get_current_user),
):
    _require_durable_storage()
    try:
        task = firestore_store.create_agent_task(user.id, payload.goal.strip())
    except Exception:
        logger.exception("Could not persist autonomous agent task")
        raise HTTPException(
            status_code=503,
            detail="Agent task storage is temporarily unavailable. No task was accepted.",
        )
    return task


@router.post(
    "/tasks/{task_id}/start",
    response_model=StartAgentTaskResponse,
    status_code=202,
)
async def start_task(
    task_id: str,
    user: UserResponse = Depends(get_current_user),
):
    _require_durable_storage()
    task = firestore_store.get_agent_task(user.id, task_id)
    if task is None:
        raise HTTPException(status_code=404, detail="Agent task not found.")
    if task.get("workflow_run_id"):
        return {
            "task_id": task_id,
            "workflow_run_id": task["workflow_run_id"],
            "status": task["status"],
            "message": "This task already has a durable workflow run.",
        }
    if task.get("status") != "queued":
        raise HTTPException(status_code=409, detail="Only queued tasks can be started.")
    if not _agent_execution_available():
        raise HTTPException(
            status_code=503,
            detail="Agent execution is disabled or its verified free-tier planner/browser configuration is incomplete.",
        )
    try:
        run = await workflow.start(
            execute_agent_task,
            user_id=user.id,
            task_id=task_id,
        )
        stored_run_id = firestore_store.set_agent_task_workflow_run(
            user.id, task_id, run.run_id
        )
        if not stored_run_id:
            raise RuntimeError("The task could not be linked to its workflow run.")
        return {
            "task_id": task_id,
            "workflow_run_id": stored_run_id,
            "status": task.get("status", "queued"),
            "message": "Durable Agent research workflow queued. Poll the task for progress.",
        }
    except HTTPException:
        raise
    except Exception:
        logger.exception("Could not start durable Agent workflow")
        raise HTTPException(
            status_code=503,
            detail="The durable workflow could not be started. The task remains saved and no paid fallback was attempted.",
        )


@router.get("/tasks", response_model=AgentTaskListResponse)
async def list_tasks(user: UserResponse = Depends(get_current_user)):
    _require_durable_storage()
    try:
        tasks = firestore_store.list_agent_tasks(user.id)
    except Exception:
        logger.exception("Could not list autonomous agent tasks")
        raise HTTPException(status_code=503, detail="Agent task storage is temporarily unavailable.")
    return {
        "tasks": tasks,
        "execution_available": _agent_execution_available(),
        "message": "Tasks are saved securely. The durable read-only research workflow is available only when its free-tier providers and feature flag are configured.",
    }


@router.get("/tasks/{task_id}", response_model=AgentTaskResponse)
async def get_task(task_id: str, user: UserResponse = Depends(get_current_user)):
    _require_durable_storage()
    try:
        task = firestore_store.get_agent_task(user.id, task_id)
    except Exception:
        logger.exception("Could not read autonomous agent task")
        raise HTTPException(status_code=503, detail="Agent task storage is temporarily unavailable.")
    if task is None:
        raise HTTPException(status_code=404, detail="Agent task not found.")
    return task


@router.post("/tasks/{task_id}/cancel", response_model=AgentTaskResponse)
async def cancel_task(task_id: str, user: UserResponse = Depends(get_current_user)):
    _require_durable_storage()
    try:
        task = firestore_store.cancel_agent_task(user.id, task_id)
    except Exception:
        logger.exception("Could not cancel autonomous agent task")
        raise HTTPException(status_code=503, detail="Agent task storage is temporarily unavailable.")
    if task is None:
        raise HTTPException(status_code=404, detail="Agent task not found.")
    run_id = task.get("workflow_run_id")
    if run_id:
        try:
            await workflow.get_run(run_id).terminate(reason="Cancelled by user.")
        except Exception:
            # Firestore cancellation remains authoritative; the worker checks status between steps.
            logger.exception("Could not signal Vercel workflow cancellation")
    return task


@router.post("/tasks/{task_id}/pause", response_model=AgentTaskResponse)
async def pause_task(task_id: str, user: UserResponse = Depends(get_current_user)):
    _require_durable_storage()
    try:
        task = firestore_store.transition_agent_task(user.id, task_id, "paused")
    except InvalidAgentTaskTransition as exc:
        raise HTTPException(status_code=409, detail=str(exc))
    except Exception:
        logger.exception("Could not pause autonomous agent task")
        raise HTTPException(status_code=503, detail="Agent task storage is temporarily unavailable.")
    if task is None:
        raise HTTPException(status_code=404, detail="Agent task not found.")
    return task


@router.post("/tasks/{task_id}/resume", response_model=AgentTaskResponse)
async def resume_task(task_id: str, user: UserResponse = Depends(get_current_user)):
    _require_durable_storage()
    try:
        task = firestore_store.transition_agent_task(user.id, task_id, "queued")
    except InvalidAgentTaskTransition as exc:
        raise HTTPException(status_code=409, detail=str(exc))
    except Exception:
        logger.exception("Could not resume autonomous agent task")
        raise HTTPException(status_code=503, detail="Agent task storage is temporarily unavailable.")
    if task is None:
        raise HTTPException(status_code=404, detail="Agent task not found.")
    return task
