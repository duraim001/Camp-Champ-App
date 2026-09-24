import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'session_manager.dart';

class ApiClient {
  static final ApiClient _instance = ApiClient._internal();
  factory ApiClient() => _instance;
  ApiClient._internal();

  // Change this to your machine's local IP or backend URL if testing on physical mobile device
  static String _activeBaseUrl = kIsWeb
      ? 'http://localhost:8000'
      : (defaultTargetPlatform == TargetPlatform.android
          ? 'http://192.168.137.1:8000'
          : 'http://localhost:8000');

  static String get baseUrl => _activeBaseUrl;

  static List<String> get _candidateUrls {
    final list = <String>[];
    void add(String u) {
      if (!list.contains(u)) list.add(u);
    }

    if (kIsWeb) {
      add('http://localhost:8000');
      add('http://127.0.0.1:8000');
      return list;
    }

    if (defaultTargetPlatform == TargetPlatform.android) {
      // 1. ADB reverse / local loopback (instant when USB/adb reverse is active)
      add('http://127.0.0.1:8000');
      // 2. Mobile Hotspot IP (Phone connected to PC hotspot)
      add('http://192.168.137.1:8000');
      // 3. Android Emulator loopback
      add('http://10.0.2.2:8000');
      // 4. Local network IPs
      add('http://10.253.122.233:8000');
      add('http://192.168.254.15:8000');

      if (_activeBaseUrl.isNotEmpty && list.contains(_activeBaseUrl)) {
        list.remove(_activeBaseUrl);
        list.insert(0, _activeBaseUrl);
      }
      return list;
    }
    return [_activeBaseUrl, 'http://localhost:8000', 'http://127.0.0.1:8000'];
  }

  String? _authToken;

  void setAuthToken(String? token) {
    _authToken = token;
  }

  String? get authToken => _authToken ?? SessionManager().token;

  Map<String, String> _headers({bool requiresAuth = true}) {
    final headers = {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
    };
    final token = authToken;
    if (requiresAuth && token != null && token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }
    return headers;
  }

  Future<http.Response> _postWithFallback(String path, {Object? body, bool requiresAuth = false, Duration? timeout}) async {
    final t = timeout ?? const Duration(milliseconds: 2500);
    final headers = _headers(requiresAuth: requiresAuth);

    for (var candidate in _candidateUrls) {
      try {
        final url = Uri.parse('$candidate$path');
        final response = await http.post(url, headers: headers, body: body).timeout(t);
        _activeBaseUrl = candidate;
        return response;
      } catch (e) {
        debugPrint('[ApiClient] _postWithFallback failed on $candidate$path: $e');
      }
    }
    throw Exception('Unable to reach backend server on any candidate URL.');
  }

  Future<http.Response> _getWithFallback(String path, {bool requiresAuth = true, Duration? timeout}) async {
    final t = timeout ?? const Duration(milliseconds: 2500);
    final headers = _headers(requiresAuth: requiresAuth);

    for (var candidate in _candidateUrls) {
      try {
        final url = Uri.parse('$candidate$path');
        final response = await http.get(url, headers: headers).timeout(t);
        _activeBaseUrl = candidate;
        return response;
      } catch (e) {
        debugPrint('[ApiClient] _getWithFallback failed on $candidate$path: $e');
      }
    }
    throw Exception('Unable to reach backend server on any candidate URL.');
  }

  // --- AUTHENTICATION ---
  Future<Map<String, dynamic>> login({
    required String username,
    required String password,
  }) async {
    try {
      final response = await _postWithFallback(
        '/auth/login',
        requiresAuth: false,
        body: jsonEncode({'username': username, 'password': password}),
      );

      final data = jsonDecode(response.body);
      if (response.statusCode == 200 && data['token'] != null) {
        setAuthToken(data['token']);
        return {'success': true, 'token': data['token'], 'user': data['user']};
      } else {
        return {
          'success': false,
          'statusCode': response.statusCode,
          'error': data['detail'] ?? 'Login failed. Please check credentials.'
        };
      }
    } catch (e) {
      debugPrint('ApiClient login error: $e');
      return {'success': false, 'error': e.toString()};
    }
  }

  Future<Map<String, dynamic>> registerFaculty({
    required String fullName,
    required String email,
    required String phone,
    required String employeeId,
    required String department,
    required String designation,
    required String degree,
    required String username,
    required String password,
  }) async {
    try {
      final response = await _postWithFallback(
        '/auth/register-faculty',
        requiresAuth: false,
        body: jsonEncode({
          'full_name': fullName,
          'email': email,
          'phone': phone,
          'employee_id': employeeId,
          'department': department,
          'designation': designation,
          'degree': degree,
          'username': username,
          'password': password,
        }),
      );

      final data = jsonDecode(response.body);
      if (response.statusCode == 200 && data['success'] == true) {
        return {'success': true, 'data': data};
      } else {
        return {'success': false, 'error': data['detail'] ?? data['message'] ?? 'Registration failed.'};
      }
    } catch (e) {
      debugPrint('ApiClient registerFaculty error: $e');
      return {'success': false, 'error': 'Failed to connect to backend: $e'};
    }
  }

  Future<Map<String, dynamic>> getMe() async {
    try {
      final response = await _getWithFallback('/auth/me', requiresAuth: true);

      if (response.statusCode == 200) {
        return {'success': true, 'user': jsonDecode(response.body)};
      } else {
        return {'success': false, 'error': 'Failed to fetch user profile'};
      }
    } catch (e) {
      debugPrint('ApiClient getMe error: $e');
      return {'success': false, 'error': e.toString()};
    }
  }

  // --- FACULTY ACCOUNT REQUESTS (ADMIN) ---
  Future<List<dynamic>?> getFacultyRequests({String? statusFilter}) async {
    try {
      var path = '/admin/faculty-requests';
      if (statusFilter != null && statusFilter.isNotEmpty && statusFilter != 'ALL') {
        path += '?status_filter=$statusFilter';
      }
      final response = await _getWithFallback(path, requiresAuth: true);

      if (response.statusCode == 200) {
        return jsonDecode(response.body) as List<dynamic>;
      }
      return null;
    } catch (e) {
      debugPrint('ApiClient getFacultyRequests error: $e');
      return null;
    }
  }

  Future<Map<String, dynamic>> approveFacultyRequest(String requestId) async {
    try {
      final response = await _postWithFallback('/admin/faculty-requests/$requestId/approve', requiresAuth: true);

      final data = jsonDecode(response.body);
      if (response.statusCode == 200) {
        return {'success': true, 'data': data};
      } else {
        return {'success': false, 'error': data['detail'] ?? 'Approval failed'};
      }
    } catch (e) {
      debugPrint('ApiClient approveFacultyRequest error: $e');
      return {'success': false, 'error': e.toString()};
    }
  }

  Future<Map<String, dynamic>> rejectFacultyRequest(String requestId, {String? reason}) async {
    try {
      final response = await _postWithFallback(
        '/admin/faculty-requests/$requestId/reject',
        requiresAuth: true,
        body: jsonEncode({'reason': reason ?? 'Application rejected.'}),
      );

      final data = jsonDecode(response.body);
      if (response.statusCode == 200) {
        return {'success': true, 'data': data};
      } else {
        return {'success': false, 'error': data['detail'] ?? 'Rejection failed'};
      }
    } catch (e) {
      debugPrint('ApiClient rejectFacultyRequest error: $e');
      return {'success': false, 'error': e.toString()};
    }
  }

  // --- TEACHERS ---
  Future<List<dynamic>?> getTeachers() async {
    try {
      final url = Uri.parse('$baseUrl/admin/teachers');
      final response = await http.get(
        url,
        headers: _headers(requiresAuth: true),
      ).timeout(const Duration(seconds: 5));

      if (response.statusCode == 200) {
        return jsonDecode(response.body) as List<dynamic>;
      }
      return null;
    } catch (e) {
      debugPrint('ApiClient getTeachers error: $e');
      return null;
    }
  }

  // --- STUDENTS ---
  Future<List<dynamic>?> getStudents({
    String? department,
    String? year,
    String? query,
  }) async {
    try {
      final params = <String, String>{};
      if (department != null && department.isNotEmpty && department != 'All') {
        params['department'] = department;
      }
      if (year != null && year.isNotEmpty && year != 'All') {
        params['year'] = year;
      }
      if (query != null && query.isNotEmpty) {
        params['query'] = query;
      }

      final uri = Uri.parse('$baseUrl/students').replace(queryParameters: params.isNotEmpty ? params : null);
      final response = await http.get(
        uri,
        headers: _headers(requiresAuth: true),
      ).timeout(const Duration(seconds: 5));

      if (response.statusCode == 200) {
        return jsonDecode(response.body) as List<dynamic>;
      }
      return null;
    } catch (e) {
      debugPrint('ApiClient getStudents error: $e');
      return null;
    }
  }

  Future<Map<String, dynamic>?> getStudentMe() async {
    try {
      final url = Uri.parse('$baseUrl/students/me');
      final response = await http.get(
        url,
        headers: _headers(requiresAuth: true),
      ).timeout(const Duration(seconds: 5));

      if (response.statusCode == 200) {
        return jsonDecode(response.body) as Map<String, dynamic>;
      }
      return null;
    } catch (e) {
      debugPrint('ApiClient getStudentMe error: $e');
      return null;
    }
  }

  Future<Map<String, dynamic>?> getStudentById(String studentId) async {
    try {
      final url = Uri.parse('$baseUrl/students/$studentId');
      final response = await http.get(
        url,
        headers: _headers(requiresAuth: true),
      ).timeout(const Duration(seconds: 5));

      if (response.statusCode == 200) {
        return jsonDecode(response.body) as Map<String, dynamic>;
      }
      return null;
    } catch (e) {
      debugPrint('ApiClient getStudentById error: $e');
      return null;
    }
  }
}
