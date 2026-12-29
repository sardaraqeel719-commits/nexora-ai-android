from vercel import workflow

from agent_workflows import wf


def test_vercel_workflow_registry_is_configured():
    assert isinstance(wf, workflow.Workflows)
