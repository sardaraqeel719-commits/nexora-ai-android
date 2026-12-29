"""Durable, read-only research workflow for NEXORA Agent."""
from __future__ import annotations

from datetime import datetime, timezone

from vercel import workflow

import firestore_store
from agent_browser import (
    BrowserWorkerUnavailable,
    _assert_public_destination,
    browser_worker_config,
    read_public_page,
)
from agent_planner import (
    PlannerUnavailable,
    create_agent_plan,
    create_local_research_plan,
    summarize_agent_research,
)
from agent_runtime import AgentPlanError, ActionKind, validate_public_http_url
from agent_task_state import InvalidAgentTaskTransition

wf = workflow.Workflows(namespace="nexoraagent")
MAX_RESEARCH_PAGES = 3


def validate_read_only_plan(plan: dict) -> list[dict]:
    """Accept only bounded public-page navigation; never execute interactions."""
    actions = plan.get("actions")
    if not isinstance(actions, list) or not actions or len(actions) > MAX_RESEARCH_PAGES:
        raise AgentPlanError("This free research worker supports 1 to 3 public pages per task.")
    safe = []
    for action in actions:
        if not isinstance(action, dict) or action.get("kind") not in {
            ActionKind.NAVIGATE.value,
            ActionKind.READ_PAGE.value,
        }:
            raise AgentPlanError(
                "This worker only supports public-page navigation and reading. "
                "No clicks, forms, uploads, purchases, or messages were executed."
            )
        url = action.get("url")
        if not isinstance(url, str) or not url.strip():
            raise AgentPlanError("Every public research step must include a URL.")
        validate_public_http_url(url)
        safe.append({
            "kind": action["kind"],
            "description": str(action.get("description", ""))[:300],
            "url": url,
            "snippet": str(action.get("snippet") or "")[:1200],
        })
    return safe


@wf.step(max_retries=2)
async def claim_task_step(user_id: int, task_id: str, worker_id: str) -> dict:
    try:
        event_id = workflow.get_step_metadata().step_id
        task = firestore_store.claim_agent_task(
            user_id, task_id, worker_id, lease_seconds=120, event_id=event_id
        )
        if task is None:
            raise workflow.FatalError("Agent task was not found.")
        return {"goal": task["goal"], "status": task["status"]}
    except InvalidAgentTaskTransition as exc:
        raise workflow.FatalError(str(exc)) from exc


@wf.step(max_retries=0)
async def plan_task_step(goal: str) -> dict:
    try:
        try:
            browser_worker_config()
        except BrowserWorkerUnavailable:
            # Without remote browser credentials, plan directly from safe public
            # search snippets so the zero-key workflow can still complete.
            import asyncio
            plan = await asyncio.to_thread(create_local_research_plan, goal)
        else:
            plan = await create_agent_plan(goal)
        actions = [
            {
                "kind": action.kind.value,
                "description": action.description,
                "url": action.url,
                "snippet": action.value[:1200] if action.value and plan.metadata.get("planner_mode") == "local_search" else "",
            }
            for action in plan.actions
        ]
        safe_actions = validate_read_only_plan({"actions": actions})
        return {"goal": plan.goal, "actions": safe_actions}
    except (PlannerUnavailable, AgentPlanError) as exc:
        raise workflow.FatalError(str(exc)) from exc


@wf.step(max_retries=2)
async def transition_task_step(
    user_id: int,
    task_id: str,
    worker_id: str,
    new_status: str,
    updates: dict | None = None,
) -> dict:
    try:
        event_id = workflow.get_step_metadata().step_id
        task = firestore_store.transition_agent_task(
            user_id,
            task_id,
            new_status,
            worker_id=worker_id,
            updates=updates,
            event_id=event_id,
        )
        if task is None:
            raise workflow.FatalError("Agent task no longer exists.")
        return {"status": task["status"], "version": task.get("version", 0)}
    except InvalidAgentTaskTransition as exc:
        raise workflow.FatalError(str(exc)) from exc


@wf.step(max_retries=2)
async def renew_task_lease_step(user_id: int, task_id: str, worker_id: str) -> None:
    try:
        event_id = workflow.get_step_metadata().step_id
        task = firestore_store.renew_agent_task_lease(
            user_id, task_id, worker_id, lease_seconds=120, event_id=event_id
        )
        if task is None:
            raise workflow.FatalError("Agent task no longer exists.")
    except InvalidAgentTaskTransition as exc:
        raise workflow.FatalError(str(exc)) from exc


@wf.step(max_retries=2)
async def update_task_progress_step(
    user_id: int,
    task_id: str,
    worker_id: str,
    updates: dict,
) -> None:
    try:
        event_id = workflow.get_step_metadata().step_id
        task = firestore_store.update_agent_task_progress(
            user_id, task_id, worker_id, updates, event_id
        )
        if task is None:
            raise workflow.FatalError("Agent task no longer exists.")
    except InvalidAgentTaskTransition as exc:
        raise workflow.FatalError(str(exc)) from exc


async def _read_public_page_impl(
    user_id: int,
    url: str,
    title: str = "",
    snippet: str = "",
) -> dict:
    try:
        use_browser = True
        try:
            browser_worker_config()
        except BrowserWorkerUnavailable:
            use_browser = False
            if not snippet.strip():
                raise

        if use_browser:
            await _assert_public_destination(url)
        else:
            validate_public_http_url(url)

        now = datetime.now(timezone.utc)
        reservation_id = workflow.get_step_metadata().step_id
        reserved = firestore_store.reserve_agent_browser_session(
            user_id,
            now.strftime("%Y-%m-%d"),
            now.strftime("%Y-%m"),
            daily_limit=3,
            monthly_limit=100,
            reservation_id=reservation_id,
            account_daily_limit=8,
        )
        if not reserved:
            raise workflow.FatalError(
                "The free research allowance is exhausted (3 pages/day per user or 100/month total)."
            )
        if not use_browser:
            return {
                "title": (title or "Public search result")[:300],
                "url": url,
                "text": snippet[:1200],
                "truncated": False,
                "source": "public_search_snippet",
            }
        return await read_public_page(url)
    except BrowserWorkerUnavailable as exc:
        raise workflow.FatalError(str(exc)) from exc
    except workflow.FatalError:
        raise
    except Exception as exc:
        raise workflow.FatalError("The public page could not be safely read.") from exc


@wf.step(max_retries=0, cancellable=True)
async def read_public_page_step(
    user_id: int,
    url: str,
    title: str = "",
    snippet: str = "",
) -> dict:
    return await _read_public_page_impl(user_id, url, title, snippet)


@wf.step(max_retries=0)
async def summarize_research_step(goal: str, pages: list[dict]) -> str:
    try:
        return await summarize_agent_research(goal, pages)
    except PlannerUnavailable as exc:
        raise workflow.FatalError(str(exc)) from exc


@wf.step(max_retries=0)
async def check_task_status_step(user_id: int, task_id: str) -> str:
    task = firestore_store.get_agent_task(user_id, task_id)
    return str(task.get("status", "missing")) if task else "missing"


@wf.step(max_retries=2)
async def fail_task_step(
    user_id: int,
    task_id: str,
    worker_id: str,
    error: str,
) -> None:
    task = firestore_store.get_agent_task(user_id, task_id)
    if not task or task.get("status") in {"completed", "failed", "cancelled"}:
        return
    try:
        event_id = workflow.get_step_metadata().step_id
        firestore_store.transition_agent_task(
            user_id,
            task_id,
            "failed",
            worker_id=worker_id,
            updates={"error": error[:1000], "current_step": "Failed"},
            event_id=event_id,
        )
    except Exception:
        # The durable workflow log retains the failure if Firestore is unavailable.
        return


@wf.workflow
async def execute_agent_task(*, user_id: int, task_id: str) -> dict:
    """Execute a short, bounded public-research task with durable steps."""
    worker_id = workflow.get_workflow_metadata().run_id
    task = await claim_task_step(user_id, task_id, worker_id)
    goal = task["goal"]
    try:
        plan = await plan_task_step(goal)
        actions = plan["actions"]
        await transition_task_step(
            user_id,
            task_id,
            worker_id,
            "running",
            {"steps_total": len(actions), "steps_completed": 0, "current_step": "Research started"},
        )

        pages: list[dict] = []
        for index, action in enumerate(actions):
            status = await check_task_status_step(user_id, task_id)
            if status == "cancelled":
                return {"status": "cancelled"}
            if status != "running":
                raise workflow.FatalError("Agent task is no longer running.")
            await renew_task_lease_step(user_id, task_id, worker_id)
            page = await read_public_page_step(
                user_id,
                action["url"],
                action.get("description", ""),
                action.get("snippet", ""),
            )
            pages.append(page)
            await update_task_progress_step(
                user_id,
                task_id,
                worker_id,
                {
                    "steps_completed": index + 1,
                    "steps_total": len(actions),
                    "current_step": f"Read page {index + 1} of {len(actions)}",
                },
            )

        await transition_task_step(user_id, task_id, worker_id, "verifying")
        if not pages or not any(str(page.get("text", "")).strip() for page in pages):
            raise workflow.FatalError("No readable public-page content was returned.")
        report = await summarize_research_step(goal, pages)
        if not report.strip():
            raise workflow.FatalError("The research report was empty.")

        sources = [
            f"- [{str(page.get('title') or page.get('url'))[:160]}]({page['url']})"
            for page in pages
        ]
        result = report + "\n\n## Sources\n" + "\n".join(sources)
        await transition_task_step(
            user_id,
            task_id,
            worker_id,
            "completed",
            {
                "steps_completed": len(actions),
                "steps_total": len(actions),
                "current_step": "Completed",
                "result": result[:30000],
                "error": None,
            },
        )
        return {"status": "completed", "result": result[:30000]}
    except Exception as exc:
        await fail_task_step(user_id, task_id, worker_id, str(exc))
        raise
