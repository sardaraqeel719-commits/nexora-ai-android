import 'dart:async';

import 'package:flutter/material.dart';

import '../services/agent_service.dart';

class AgentWorkspaceScreen extends StatefulWidget {
  const AgentWorkspaceScreen({super.key, AgentService? service})
      : _service = service;

  final AgentService? _service;

  @override
  State<AgentWorkspaceScreen> createState() => _AgentWorkspaceScreenState();
}

class _AgentWorkspaceScreenState extends State<AgentWorkspaceScreen> {
  static const _accent = Color(0xFF91A9FF);
  late final AgentService _service = widget._service ?? AgentService();
  final _goalController = TextEditingController();
  AgentTaskList? _taskList;
  Map<String, dynamic>? _plan;
  bool _loading = true;
  bool _busy = false;
  String? _error;
  String? _notice;
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _goalController.dispose();
    _pollTimer?.cancel();
    if (widget._service == null) _service.close();
    super.dispose();
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await _service.listTasks();
      if (!mounted) return;
      setState(() {
        _taskList = result;
        _loading = false;
      });
      _syncTaskPolling();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }


  void _syncTaskPolling() {
    final hasActiveTask = _taskList?.tasks.any(
          (task) => const {'planning', 'running', 'verifying', 'awaiting_approval'}
              .contains(task.status),
        ) ??
        false;
    if (hasActiveTask && _pollTimer == null) {
      _pollTimer = Timer.periodic(const Duration(seconds: 8), (_) {
        if (!mounted || _loading || _busy) return;
        _refresh();
      });
    } else if (!hasActiveTask) {
      _pollTimer?.cancel();
      _pollTimer = null;
    }
  }

  Future<void> _run(Future<void> Function() action, String successMessage) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      await action();
      if (!mounted) return;
      setState(() => _notice = successMessage);
      await _refresh();
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _previewPlan() async {
    final goal = _goalController.text.trim();
    if (goal.length < 8) {
      setState(() => _error = 'Please describe your task in at least 8 characters.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
      _plan = null;
    });
    try {
      final plan = await _service.plan(goal);
      if (!mounted) return;
      setState(() => _plan = plan);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveTask() async {
    final goal = _goalController.text.trim();
    if (goal.length < 8) {
      setState(() => _error = 'Please describe your task in at least 8 characters.');
      return;
    }
    await _run(() async {
      await _service.createTask(goal);
      _goalController.clear();
      _plan = null;
    }, 'Task saved. Execution will remain disabled until the free providers are configured.');
  }

  Future<void> _startTask(AgentTask task) async {
    await _run(() => _service.startTask(task.id), 'Task sent to the Agent workflow.');
  }

  Future<void> _taskAction(AgentTask task, String action) async {
    await _run(() async {
      if (action == 'cancel') {
        await _service.cancelTask(task.id);
      } else if (action == 'pause') {
        await _service.pauseTask(task.id);
      } else {
        await _service.resumeTask(task.id);
      }
    }, 'Task updated.');
  }

  Color _statusColor(String status) {
    switch (status) {
      case 'completed':
        return const Color(0xFF5BD6A0);
      case 'failed':
        return const Color(0xFFFF7777);
      case 'running':
      case 'planning':
      case 'verifying':
        return const Color(0xFFFFD479);
      default:
        return _accent;
    }
  }

  Widget _taskCard(AgentTask task) {
    final status = task.status;
    final canCancel = !const {'completed', 'failed', 'cancelled'}.contains(status);
    final canPause = status == 'queued';
    final canResume = status == 'paused';
    final canStart = status == 'queued' && (_taskList?.executionAvailable ?? false);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF111D32),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Expanded(child: Text(task.goal, style: const TextStyle(fontWeight: FontWeight.w600))),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
              decoration: BoxDecoration(
                color: _statusColor(status).withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(status.replaceAll('_', ' ').toUpperCase(),
                  style: TextStyle(color: _statusColor(status), fontSize: 10, fontWeight: FontWeight.bold)),
            ),
          ]),
          if (task.currentStep?.isNotEmpty == true) ...[
            const SizedBox(height: 8),
            Text(task.currentStep!, style: const TextStyle(color: Colors.white70, fontSize: 12)),
          ],
          if (task.stepsTotal > 0) ...[
            const SizedBox(height: 8),
            LinearProgressIndicator(value: (task.stepsCompleted / task.stepsTotal).clamp(0.0, 1.0).toDouble()),
            const SizedBox(height: 4),
            Text('${task.stepsCompleted} / ${task.stepsTotal} steps', style: const TextStyle(color: Colors.white60, fontSize: 11)),
          ],
          if (task.result?.isNotEmpty == true) ...[
            const SizedBox(height: 10),
            Text(task.result!, style: const TextStyle(fontSize: 13)),
          ],
          if (task.error?.isNotEmpty == true) ...[
            const SizedBox(height: 8),
            Text(task.error!, style: const TextStyle(color: Color(0xFFFF8B8B), fontSize: 12)),
          ],
          if (task.requiresApproval) ...[
            const SizedBox(height: 8),
            const Text('User approval is required before this action.', style: TextStyle(color: Color(0xFFFFD479), fontSize: 12)),
          ],
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 4, children: [
            if (canStart)
              TextButton.icon(
                onPressed: _busy ? null : () => _startTask(task),
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text('Start'),
              ),
            if (canPause)
              TextButton.icon(
                onPressed: _busy ? null : () => _taskAction(task, 'pause'),
                icon: const Icon(Icons.pause_rounded),
                label: const Text('Pause'),
              ),
            if (canResume)
              TextButton.icon(
                onPressed: _busy ? null : () => _taskAction(task, 'resume'),
                icon: const Icon(Icons.play_circle_outline),
                label: const Text('Resume'),
              ),
            if (canCancel)
              TextButton.icon(
                onPressed: _busy ? null : () => _taskAction(task, 'cancel'),
                icon: const Icon(Icons.close_rounded),
                label: const Text('Cancel'),
              ),
          ]),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tasks = _taskList?.tasks ?? const <AgentTask>[];
    return Scaffold(
      appBar: AppBar(
        title: const Text('Autonomous Agent'),
        actions: [
          IconButton(
            onPressed: _busy || _loading ? null : _refresh,
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Refresh tasks',
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFF263D78), Color(0xFF17294D)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(18),
            ),
            child: const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.travel_explore_rounded, size: 28),
                SizedBox(height: 10),
                Text('Give the Agent a goal', style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
                SizedBox(height: 6),
                Text('Create a task, review its proposed plan, and track its progress. The first worker milestone supports read-only public research only.', style: TextStyle(color: Colors.white70, fontSize: 12)),
              ],
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _goalController,
            minLines: 3,
            maxLines: 6,
            maxLength: 4000,
            decoration: InputDecoration(
              hintText: 'Example: Research three public sources about solar energy and summarize the key findings.',
              filled: true,
              fillColor: const Color(0xFF111D32),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
            ),
          ),
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _busy ? null : _previewPlan,
                icon: const Icon(Icons.preview_outlined),
                label: const Text('Preview plan'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.icon(
                onPressed: _busy ? null : _saveTask,
                icon: const Icon(Icons.save_outlined),
                label: const Text('Save task'),
              ),
            ),
          ]),
          if (_busy) ...[
            const SizedBox(height: 12),
            const LinearProgressIndicator(),
          ],
          if (_notice != null) ...[
            const SizedBox(height: 12),
            Text(_notice!, style: const TextStyle(color: Color(0xFF5BD6A0), fontSize: 12)),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: const TextStyle(color: Color(0xFFFF8B8B), fontSize: 12)),
          ],
          if (_plan != null) ...[
            const SizedBox(height: 18),
            const Text('Proposed plan (not executed)', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            ...((_plan!['actions'] as List? ?? const []).map((action) {
              final item = action is Map ? action : const {};
              return ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.radio_button_checked, color: _accent),
                title: Text(item['description']?.toString() ?? item['kind']?.toString() ?? 'Step'),
                subtitle: Text(item['requires_approval'] == true ? 'Approval required' : 'Read-only proposal'),
              );
            })),
            const Text('A plan is only a proposal. No website action has been performed.', style: TextStyle(color: Colors.white60, fontSize: 11)),
          ],
          const SizedBox(height: 22),
          Row(children: [
            const Expanded(child: Text('Your tasks', style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold))),
            if (_taskList?.executionAvailable == true)
              const Text('Execution ready', style: TextStyle(color: Color(0xFF5BD6A0), fontSize: 11))
            else
              const Text('Execution not configured', style: TextStyle(color: Colors.white54, fontSize: 11)),
          ]),
          if (_taskList?.message?.isNotEmpty == true) ...[
            const SizedBox(height: 5),
            Text(_taskList!.message!, style: const TextStyle(color: Colors.white54, fontSize: 11)),
          ],
          const SizedBox(height: 10),
          if (_loading)
            const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
          else if (tasks.isEmpty)
            const Padding(padding: EdgeInsets.symmetric(vertical: 18), child: Text('No Agent tasks yet.', style: TextStyle(color: Colors.white60)))
          else
            ...tasks.map(_taskCard),
        ],
      ),
    );
  }
}
