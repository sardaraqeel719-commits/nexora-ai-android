"""Vercel durable workflow registry for NEXORA Agent tasks."""
from vercel import workflow

# Dedicated queue namespace keeps Agent task messages isolated from other workflows.
wf = workflow.Workflows(namespace="nexora-agent")
