"""Authenticated API for durable NEXORA autonomous-agent task requests.

Tasks remain queued until a separately deployed, isolated worker is available.
This API never pretends to execute a task.
"""
import logging
from typing import Literal

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field

import firestore_store
from auth import UserResponse, get_current_user
from agent_planner import PlannerUnavailable, create_agent_plan
from agent_task_state import InvalidAgentTaskTransition
from agent_browser import BrowserWorkerUnavailable, browser_worker_config, read_public_page, _assert_public_destination
from datetime import datetime, timezone

logger = logging.getLogger(__name__)
router = APIRouter(prefix="/v1/agent", tags=["autonomous-agent"])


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


class AgentTaskListResponse(BaseModel):
    tasks: list[AgentTaskResponse]
    execution_available: bool = False
    message: str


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
        "execution_available": False,
        "message": "Plan generated and policy-validated. No browser actions have been executed.",
    }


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
        "execution_available": False,
        "message": "Tasks are saved securely but are not yet executed; the isolated browser worker is the next milestone.",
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
