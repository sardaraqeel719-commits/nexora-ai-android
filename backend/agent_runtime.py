"""Safety-first primitives for the NEXORA autonomous agent.

This module validates proposed plans and classifies sensitive actions. It does
not execute browser actions; execution belongs in a separately isolated worker.
"""
from __future__ import annotations
import ipaddress
from dataclasses import dataclass, field
from enum import Enum
from urllib.parse import urlsplit

class AgentPlanError(ValueError):
    """Raised when a proposed plan violates structural or safety limits."""

class ActionKind(str, Enum):
    NAVIGATE = "navigate"
    READ_PAGE = "read_page"
    CLICK = "click"
    FILL = "fill"
    SUBMIT = "submit"
    DOWNLOAD = "download"
    UPLOAD = "upload"
    PURCHASE = "purchase"
    SEND_MESSAGE = "send_message"
    DELETE_ACCOUNT = "delete_account"
    ACCEPT_LEGAL = "accept_legal"

SENSITIVE_ACTIONS = {
    ActionKind.SUBMIT, ActionKind.UPLOAD, ActionKind.PURCHASE,
    ActionKind.SEND_MESSAGE, ActionKind.DELETE_ACCOUNT, ActionKind.ACCEPT_LEGAL,
}

@dataclass(frozen=True)
class AgentAction:
    kind: ActionKind
    description: str
    url: str | None = None
    selector: str | None = None
    value: str | None = None
    requires_approval: bool = False

    def validate(self) -> None:
        if not self.description.strip():
            raise AgentPlanError("Every action needs a human-readable description.")
        if self.url is not None:
            validate_public_http_url(self.url)
        if self.kind in {ActionKind.CLICK, ActionKind.FILL, ActionKind.SUBMIT}:
            if not self.selector or not self.selector.strip():
                raise AgentPlanError(f"{self.kind.value} requires a selector.")
        if self.kind == ActionKind.FILL and self.value is None:
            raise AgentPlanError("fill requires a value.")
        if self.kind in SENSITIVE_ACTIONS and not self.requires_approval:
            raise AgentPlanError(
                f"{self.kind.value} is sensitive and must require explicit user approval."
            )

@dataclass(frozen=True)
class AgentPlan:
    goal: str
    actions: tuple[AgentAction, ...]
    max_steps: int = 20
    metadata: dict[str, str] = field(default_factory=dict)

    def validate(self) -> None:
        if not self.goal.strip():
            raise AgentPlanError("A plan must have a goal.")
        if not self.actions:
            raise AgentPlanError("A plan must contain at least one action.")
        if self.max_steps < 1 or self.max_steps > 20:
            raise AgentPlanError("max_steps must be between 1 and 20.")
        if len(self.actions) > self.max_steps:
            raise AgentPlanError("The plan contains more actions than max_steps.")
        for action in self.actions:
            action.validate()

def validate_public_http_url(url: str) -> str:
    """Reject unsafe URL forms before navigation; worker must also validate DNS/redirects."""
    try:
        parsed = urlsplit(url.strip())
        if parsed.scheme not in {"http", "https"}:
            raise AgentPlanError("Only HTTP and HTTPS URLs are allowed.")
        if not parsed.hostname or parsed.username or parsed.password:
            raise AgentPlanError("URL must have a public hostname and no embedded credentials.")
        if parsed.port is not None and not (1 <= parsed.port <= 65535):
            raise AgentPlanError("Invalid URL port.")
        host = parsed.hostname.rstrip(".").lower()
        if host in {"localhost", "localhost.localdomain"} or host.endswith(".local"):
            raise AgentPlanError("Local network destinations are not allowed.")
        try:
            address = ipaddress.ip_address(host)
        except ValueError:
            address = None
        if address is not None and (
            address.is_private or address.is_loopback or address.is_link_local
            or address.is_reserved or address.is_multicast or address.is_unspecified
        ):
            raise AgentPlanError("Private or non-public IP destinations are not allowed.")
        return url.strip()
    except ValueError as exc:
        if isinstance(exc, AgentPlanError):
            raise
        raise AgentPlanError("Malformed URL.") from exc

def needs_user_approval(action: AgentAction) -> bool:
    """Approval is mandatory for irreversible or externally visible actions."""
    return action.requires_approval or action.kind in SENSITIVE_ACTIONS
