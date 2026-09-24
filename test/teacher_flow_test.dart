import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:smart_sec/core/config/supabase_config.dart';
import 'package:smart_sec/services/faculty_request_service.dart';
import 'package:smart_sec/services/mock_teacher_service.dart';
import 'package:smart_sec/services/session_manager.dart';
import 'package:smart_sec/services/api_client.dart';
import 'package:smart_sec/models/faculty_account_request.dart';
import 'package:smart_sec/features/authentication/data/mock_auth_service.dart';

class TestHttpOverrides extends HttpOverrides {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  HttpOverrides.global = TestHttpOverrides();

  setUpAll(() async {
    await Supabase.initialize(
      url: SupabaseConfig.supabaseUrl,
      anonKey: SupabaseConfig.supabaseAnonKey,
    );
  });

  final ts = DateTime.now().millisecondsSinceEpoch;
  final emp1 = 'TF1_$ts';
  final user1 = 'tf1user_$ts';
  final email1 = 'tf1_$ts@sengunthar.ac.in';

  final emp2 = 'TF2_$ts';
  final user2 = 'tf2user_$ts';
  final email2 = 'tf2_$ts@sengunthar.ac.in';

  group('Teacher Flow & Profile Tests', () {
    final facultyService = FacultyRequestService();
    final teacherService = MockTeacherService();

    test('1. Test Faculty One Registration with Degree M.Tech', () async {
      final result = await facultyService.submitRequest(
        fullName: 'Test Faculty One',
        email: email1,
        phone: '+91 98765 43210',
        employeeId: emp1,
        department: 'Artificial Intelligence and Data Science',
        designation: 'Assistant Professor',
        degree: 'M.Tech',
        username: user1,
        password: 'testpassword',
      );

      expect(result['success'], isTrue);
      final req = result['request'] as FacultyAccountRequestModel;
      expect(req.fullName, equals('Test Faculty One'));
      expect(req.degree, equals('M.Tech'));
      expect(req.designation, equals('Assistant Professor'));
      expect(req.status, equals('PENDING'));
    });

    test('2. PENDING account cannot log in', () async {
      final loginResult = await facultyService.authenticateTeacher(
        username: user1,
        password: 'testpassword',
      );

      expect(loginResult['success'], isFalse);
      expect(loginResult['status'], equals('PENDING'));
    });

    test('3. Admin approves Test Faculty One request', () async {
      // Authenticate as Admin to obtain JWT token for getFacultyRequests & approve
      final loginRes = await ApiClient().login(username: 'admin', password: 'admin123');
      expect(loginRes['success'], isTrue);
      SessionManager().setUser(role: 'ADMIN', name: 'Admin', username: 'admin', token: loginRes['token']);

      final requests = await facultyService.fetchRequests(statusFilter: 'PENDING');
      final target = requests.firstWhere((r) => r.employeeId == emp1);

      final approveResult = await facultyService.approveRequest(
        requestId: target.id,
        adminId: 'ADMIN-001',
      );

      expect(approveResult['success'], isTrue);
    });

    test('4. Test Faculty One logs in successfully after approval', () async {
      final loginResult = await facultyService.authenticateTeacher(
        username: user1,
        password: 'testpassword',
      );

      expect(loginResult['success'], isTrue);
      expect(loginResult['status'], equals('APPROVED'));
      expect(loginResult['userId'], equals(emp1));
      expect(loginResult['facultyName'], equals('Test Faculty One'));

      // Simulate session setting
      SessionManager().setUserSession(UserRole.teacher, loginResult['userId']);
      expect(SessionManager().currentUserId, equals(emp1));
    });

    test('5. Teacher Profile returns real Test Faculty One details and M.Tech degree', () async {
      final profile = await teacherService.getTeacherProfile(emp1);

      expect(profile.name, equals('Test Faculty One'));
      expect(profile.designation, equals('Assistant Professor'));
      expect(profile.department, equals('Artificial Intelligence and Data Science'));
      expect(profile.degree, equals('M.Tech'));
      expect(profile.name, isNot(equals('Karthik')));
    });

    test('6. Test Faculty Two Registration with Degree Ph.D.', () async {
      final result = await facultyService.submitRequest(
        fullName: 'Test Faculty Two',
        email: email2,
        phone: '+91 98765 43211',
        employeeId: emp2,
        department: 'Computer Science & Engineering',
        designation: 'Associate Professor',
        degree: 'Ph.D.',
        username: user2,
        password: 'testpassword2',
      );

      expect(result['success'], isTrue);
      final req = result['request'] as FacultyAccountRequestModel;
      expect(req.fullName, equals('Test Faculty Two'));
      expect(req.degree, equals('Ph.D.'));

      // Admin approves Test Faculty Two
      final adminLoginRes = await ApiClient().login(username: 'admin', password: 'admin123');
      expect(adminLoginRes['success'], isTrue);
      SessionManager().setUser(role: 'ADMIN', name: 'Admin', username: 'admin', token: adminLoginRes['token']);

      final approveResult = await facultyService.approveRequest(
        requestId: req.id,
        adminId: 'ADMIN-001',
      );
      expect(approveResult['success'], isTrue);

      // Login as Test Faculty Two
      final loginResult = await facultyService.authenticateTeacher(
        username: user2,
        password: 'testpassword2',
      );
      expect(loginResult['success'], isTrue);

      // Profile verification
      final profile = await teacherService.getTeacherProfile(emp2);
      expect(profile.name, equals('Test Faculty Two'));
      expect(profile.designation, equals('Associate Professor'));
      expect(profile.degree, equals('Ph.D.'));
      expect(profile.name, isNot(equals('Karthik')));
    });
  });
}
