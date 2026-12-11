import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'auth/workos_client.dart';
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

  Future<Me> me() async => Me.fromJson(await _get('/me'));

  /// The templates the creator can pick from, in picker order.
  Future<List<Template>> formats() async {
    final body = await _get('/formats');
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
  Future<Map<String, Object?>> _get(String path) async {
    var response = await _send(path, await _token(_tokens.accessToken));
    if (response.statusCode == 401) {
      response = await _send(path, await _token(_tokens.refresh));
      if (response.statusCode == 401) {
        await _tokens.rejected();
        throw const ApiException(ApiError.signedOut, status: 401);
      }
    }
    if (response.statusCode != 200) {
      throw ApiException(ApiError.server, status: response.statusCode);
    }
    try {
      return jsonDecode(response.body) as Map<String, Object?>;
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

  Future<http.Response> _send(String path, String token) async {
    try {
      return await _client
          .get(
            base.replace(path: '${base.path}$path'),
            headers: {
              'Authorization': 'Bearer $token',
              'Accept': 'application/json',
            },
          )
          .timeout(timeout);
    } on TimeoutException {
      throw const ApiException(ApiError.network);
    } on http.ClientException {
      throw const ApiException(ApiError.network);
    }
  }
}
