import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'auth/workos_client.dart';
import 'format_plan.dart';
import 'templates.dart';

abstract interface class AccessTokenSource {
  /// A token that isn't about to expire, or null when signed out.
  Future<String?> accessToken();

  /// A brand-new token after the API rejected the last one, or null if the
  /// session is gone.
  Future<String?> refresh();

  /// The API still says 401 after a refresh: sign the creator out.
  Future<void> rejected();
}

/// Why a call to the API failed. [signedOut] means the session is gone and
/// the creator has to sign in again; the rest are worth a retry.
enum ApiError { signedOut, network, server }

class ApiException implements Exception {
  const ApiException(this.error, {this.status});

  final ApiError error;
  final int? status;

  @override
  String toString() => 'ApiException(${error.name}, status: $status)';
}

/// What the API knows about the signed-in creator.
class Me {
  const Me({required this.userId});

  factory Me.fromJson(Map<String, Object?> json) =>
      Me(userId: json['user_id'] as String);

  final String userId;
}

/// The api Worker at `day30.build40for40.com/api/v1`. Every call carries the
/// creator's WorkOS access token.
class Api {
  Api({
    required this.base,
    required this._tokens,
    http.Client? client,
    this.timeout = const Duration(seconds: 20),
  }) : _client = client ?? http.Client();

  final Uri base;
  final Duration timeout;
  final AccessTokenSource _tokens;
  final http.Client _client;

  Future<Me> me() async => Me.fromJson(await _request('/me'));

  Future<ReelPlan> plan(String idea, ReelFormat format) async {
    final json = await _request(
      '/plan',
      body: jsonEncode({'idea': idea, 'format': format.id}),
      requestTimeout: const Duration(seconds: 50),
    );
    try {
      return ReelPlan.fromJson(json);
    } on Object {
      throw const ApiException(ApiError.server, status: 502);
    }
  }

  /// The templates the creator can pick from, in picker order.
  Future<List<Template>> formats() async {
    final body = await _request('/formats');
    try {
      return [
        for (final format in body['formats'] as List)
          Template.fromJson(format as Map<String, Object?>),
      ];
    } on TypeError {
      throw const ApiException(ApiError.server, status: 200);
    }
  }

  /// Sends with a fresh token, refreshing once on a 401.
  Future<Map<String, Object?>> _request(
    String path, {
    String? body,
    Duration? requestTimeout,
  }) async {
    Future<http.Response> send(String token) =>
        _send(path, token, body, requestTimeout ?? timeout);
    var response = await send(await _token(_tokens.accessToken));
    if (response.statusCode == 401) {
      response = await send(await _token(_tokens.refresh));
      if (response.statusCode == 401) {
        await _tokens.rejected();
        throw const ApiException(ApiError.signedOut, status: 401);
      }
    }
    if (response.statusCode != 200) {
      throw ApiException(ApiError.server, status: response.statusCode);
    }
    try {
      return jsonDecode(utf8.decode(response.bodyBytes))
          as Map<String, Object?>;
    } on Object {
      throw ApiException(ApiError.server, status: response.statusCode);
    }
  }

  Future<String> _token(Future<String?> Function() get) async {
    final String? token;
    try {
      token = await get();
    } on WorkosException {
      throw const ApiException(ApiError.network);
    }
    if (token == null) throw const ApiException(ApiError.signedOut);
    return token;
  }

  Future<http.Response> _send(
    String path,
    String token,
    String? body,
    Duration requestTimeout,
  ) async {
    final url = base.replace(path: '${base.path}$path');
    final headers = {
      'Authorization': 'Bearer $token',
      'Accept': 'application/json',
      if (body != null) 'Content-Type': 'application/json; charset=utf-8',
    };
    try {
      final response = body == null
          ? _client.get(url, headers: headers)
          : _client.post(url, headers: headers, body: utf8.encode(body));
      return await response.timeout(requestTimeout);
    } on TimeoutException {
      throw const ApiException(ApiError.network);
    } on http.ClientException {
      throw const ApiException(ApiError.network);
    }
  }
}
