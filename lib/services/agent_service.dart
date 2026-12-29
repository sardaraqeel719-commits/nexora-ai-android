import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

class AgentTask {
  const AgentTask({
    required this.id,
    required this.goal,
    required this.status,
    this.currentStep,
    this.stepsCompleted = 0,
    this.stepsTotal = 0,
    this.requiresApproval = false,
    this.result,
    this.error,
    this.createdAt,
    this.updatedAt,
    this.workflowRunId,
  });

  final String id;
  final String goal;
  final String status;
  final String? currentStep;
  final int stepsCompleted;
  final int stepsTotal;
  final bool requiresApproval;
  final String? result;
  final String? error;
  final String? createdAt;
  final String? updatedAt;
  final String? workflowRunId;

  factory AgentTask.fromJson(Map<String, dynamic> json) => AgentTask(
        id: json['id']?.toString() ?? '',
        goal: json['goal']?.toString() ?? '',
        status: json['status']?.toString() ?? 'unknown',
        currentStep: json['current_step']?.toString(),
        stepsCompleted: json['steps_completed'] as int? ?? 0,
        stepsTotal: json['steps_total'] as int? ?? 0,
        requiresApproval: json['requires_approval'] == true,
        result: json['result']?.toString(),
        error: json['error']?.toString(),
        createdAt: json['created_at']?.toString(),
        updatedAt: json['updated_at']?.toString(),
        workflowRunId: json['workflow_run_id']?.toString(),
      );
}

class AgentTaskList {
  const AgentTaskList({required this.tasks, required this.executionAvailable, this.message});
  final List<AgentTask> tasks;
  final bool executionAvailable;
  final String? message;
}

class AgentChatSource {
  const AgentChatSource({required this.title, required this.url, this.snippet = ''});
  final String title;
  final String url;
  final String snippet;

  factory AgentChatSource.fromJson(Map<String, dynamic> json) => AgentChatSource(
        title: json['title']?.toString() ?? 'Public source',
        url: json['url']?.toString() ?? '',
        snippet: json['snippet']?.toString() ?? '',
      );
}

class AgentChatResponse {
  const AgentChatResponse({required this.reply, required this.sources, required this.message});
  final String reply;
  final List<AgentChatSource> sources;
  final String message;
}

class AgentService {
  AgentService({
    http.Client? client,
    String? baseUrl,
    Future<String?> Function()? tokenProvider,
  })  : _client = client ?? http.Client(),
        _baseUrl = baseUrl ?? const String.fromEnvironment(
          'AGENT_API_BASE_URL',
          defaultValue: String.fromEnvironment('API_BASE_URL'),
        ),
        _tokenProvider = tokenProvider ?? _readStoredToken;

  final http.Client _client;
  final String _baseUrl;
  final Future<String?> Function() _tokenProvider;
  static const FlutterSecureStorage _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(migrateWithBackup: true),
  );

  static Future<String?> _readStoredToken() => _storage.read(key: 'nexora_access_token');

  Uri _uri(String path) {
    if (_baseUrl.trim().isEmpty) {
      throw Exception('Agent server is not connected. Backend deployment is required.');
    }
    return Uri.parse('${_baseUrl.replaceFirst(RegExp(r'/+$'), '')}$path');
  }

  Future<Map<String, String>> _headers({bool json = false}) async {
    final token = await _tokenProvider();
    if (token == null || token.isEmpty) {
      throw Exception('Please sign in again to use Autonomous Agent.');
    }
    return {
      if (json) 'Content-Type': 'application/json',
      'Authorization': 'Bearer $token',
    };
  }

  Map<String, dynamic> _decode(http.Response response) {
    dynamic decoded;
    try {
      decoded = jsonDecode(response.body);
    } catch (_) {
      decoded = <String, dynamic>{};
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final detail = decoded is Map ? decoded['detail'] : null;
      final message = detail is Map
          ? detail['message']?.toString()
          : detail?.toString();
      throw Exception(message?.isNotEmpty == true
          ? message
          : 'Agent server error (${response.statusCode}).');
    }
    if (decoded is! Map<String, dynamic>) {
      throw Exception('Agent server returned an invalid response.');
    }
    return decoded;
  }

  Future<AgentTaskList> listTasks() async {
    final response = await _client
        .get(_uri('/v1/agent/tasks'), headers: await _headers())
        .timeout(const Duration(seconds: 25));
    final data = _decode(response);
    final raw = data['tasks'];
    return AgentTaskList(
      tasks: raw is List
          ? raw.whereType<Map>().map((item) => AgentTask.fromJson(Map<String, dynamic>.from(item))).toList()
          : const [],
      executionAvailable: data['execution_available'] == true,
      message: data['message']?.toString(),
    );
  }

  Future<Map<String, dynamic>> plan(String goal) async {
    final response = await _client
        .post(
          _uri('/v1/agent/plan'),
          headers: await _headers(json: true),
          body: jsonEncode({'goal': goal.trim()}),
        )
        .timeout(const Duration(seconds: 35));
    return _decode(response);
  }


  Future<AgentChatResponse> researchMessage(String message, {List<String> context = const []}) async {
    final response = await _client
        .post(
          _uri('/v1/agent/chat'),
          headers: await _headers(json: true),
          body: jsonEncode({'message': message.trim(), 'context': context}),
        )
        .timeout(const Duration(seconds: 50));
    final data = _decode(response);
    final rawSources = data['sources'];
    return AgentChatResponse(
      reply: data['reply']?.toString() ?? '',
      sources: rawSources is List
          ? rawSources.whereType<Map>().map((item) =>
              AgentChatSource.fromJson(Map<String, dynamic>.from(item))).toList()
          : const [],
      message: data['message']?.toString() ?? '',
    );
  }

  Future<AgentTask> createTask(String goal) async {
    final response = await _client
        .post(
          _uri('/v1/agent/tasks'),
          headers: await _headers(json: true),
          body: jsonEncode({'goal': goal.trim()}),
        )
        .timeout(const Duration(seconds: 25));
    return AgentTask.fromJson(_decode(response));
  }

  Future<void> startTask(String id) async {
    final response = await _client
        .post(_uri('/v1/agent/tasks/$id/start'), headers: await _headers())
        .timeout(const Duration(seconds: 25));
    _decode(response);
  }

  Future<AgentTask> _taskAction(String id, String action) async {
    final response = await _client
        .post(_uri('/v1/agent/tasks/$id/$action'), headers: await _headers())
        .timeout(const Duration(seconds: 25));
    return AgentTask.fromJson(_decode(response));
  }

  Future<AgentTask> cancelTask(String id) => _taskAction(id, 'cancel');
  Future<AgentTask> pauseTask(String id) => _taskAction(id, 'pause');
  Future<AgentTask> resumeTask(String id) => _taskAction(id, 'resume');

  void close() => _client.close();
}
