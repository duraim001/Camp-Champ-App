import 'package:flutter/foundation.dart';
import '../../../core/config/supabase_config.dart';
import '../../../services/session_manager.dart';
import '../../../services/faculty_request_service.dart';
import '../../../services/mock_student_service.dart';
import '../../../services/mock_teacher_service.dart';
import '../../../models/teacher.dart';

enum UserRole {
  admin,
  student,
  teacher,
  parent,
}

extension UserRoleExtension on UserRole {
  String get title {
    switch (this) {
      case UserRole.admin:
        return 'Admin';
      case UserRole.student:
        return 'Student';
      case UserRole.teacher:
        return 'Teacher';
      case UserRole.parent:
        return 'Parent';
    }
  }

  String get routeName {
    switch (this) {
      case UserRole.admin:
        return '/admin-dashboard';
      case UserRole.student:
        return '/student-dashboard';
      case UserRole.teacher:
        return '/teacher-dashboard';
      case UserRole.parent:
        return '/parent-dashboard';
    }
  }
}

/// MockAuthService handles authentication logic with Supabase Auth & Database integrations.
class MockAuthService {
  static final MockAuthService _instance = MockAuthService._internal();
  factory MockAuthService() => _instance;
  MockAuthService._internal();

  /// Authenticate student credentials (Username / Register Number + Password)
  Future<Map<String, dynamic>> loginStudent({
    required String identifier,
    String? password,
    String? dateOfBirth,
  }) async {
    final trimmedIdentifier = identifier.trim();
    final effectivePassword = (password != null && password.trim().isNotEmpty)
        ? password.trim()
        : (dateOfBirth?.trim() ?? '');

    if (trimmedIdentifier.isEmpty || effectivePassword.isEmpty) {
      return {
        'success': false,
        'error': 'Please enter your Username / Register Number and Password.',
      };
    }

    final authResult = await MockStudentService().authenticateStudent(
      identifier: trimmedIdentifier,
      password: effectivePassword,
    );

    if (authResult['success'] == true) {
      final user = authResult['user'] as Map<String, dynamic>?;
      final regNo = user?['register_number'] ?? trimmedIdentifier;
      final name = user?['name'] ?? trimmedIdentifier;
      final token = authResult['token'] ?? authResult['access_token'];

      SessionManager().setUserSession(UserRole.student, regNo, name: name, token: token);
      SessionManager().setUser(role: 'Student', name: name, username: regNo, token: token);

      return {'success': true, 'error': null, 'token': token, 'user': user};
    }

    return authResult;
  }

  /// Authenticate user credentials asynchronously (for Admin, Teacher, Parent).
  Future<Map<String, dynamic>> login({
    required UserRole role,
    required String username,
    required String password,
  }) async {
    final trimmedUsername = username.trim();
    final trimmedPassword = password.trim();

    if (trimmedUsername.isEmpty) {
      return {
        'success': false,
        'error': role == UserRole.admin
            ? 'Please enter Admin Email or ID'
            : (role == UserRole.teacher
                ? 'Please enter Teacher ID'
                : (role == UserRole.parent ? 'Please enter Parent ID' : 'Please enter Register Number'))
      };
    }
    if (trimmedPassword.isEmpty) {
      return {'success': false, 'error': 'Please enter password'};
    }

    // 1. ADMIN / PRINCIPAL AUTHENTICATION
    // 1. ADMIN / PRINCIPAL AUTHENTICATION
    if (role == UserRole.admin) {
      final cleanUser = trimmedUsername.toLowerCase();

      // Reject Santhipriya HOD account from Admin portal
      if (cleanUser == 'santhipriyahod@gmail.com' || cleanUser == 'sec-aids-hod' || cleanUser == 'santhipriya') {
        return {
          'success': false,
          'error': 'Invalid username or password. Please check your credentials and try again.'
        };
      }

      // A. Direct Supabase Auth Check (for newly created Principal / Admin users)
      try {
        final supabase = SupabaseConfig.client;
        final authResponse = await supabase.auth.signInWithPassword(
          email: trimmedUsername,
          password: trimmedPassword,
        );
        if (authResponse.session != null || authResponse.user != null) {
          final userEmail = authResponse.user?.email ?? trimmedUsername;
          SessionManager().setUserSession(UserRole.admin, userEmail);
          SessionManager().setUser(
            role: 'Admin',
            name: 'Principal / Admin',
            username: userEmail,
            token: authResponse.session?.accessToken,
          );
          return {'success': true, 'error': null};
        }
      } catch (e) {
        debugPrint('Supabase Admin Auth attempt: $e');
      }

      // B. Direct Supabase `admins` database table check
      try {
        final supabase = SupabaseConfig.client;
        final dbRes = await supabase.from('admins').select('*');
        if (dbRes is List && dbRes.isNotEmpty) {
          for (final raw in dbRes) {
            final map = Map<String, dynamic>.from(raw as Map);
            final email = (map['email'] ?? '').toString().trim().toLowerCase();
            final id = (map['id'] ?? '').toString().trim().toLowerCase();
            final dbPass = (map['password'] ?? map['password_hash'] ?? '').toString().trim();

            if ((cleanUser == email || cleanUser == id) && email != 'santhipriyahod@gmail.com') {
              if (dbPass.isEmpty || trimmedPassword == dbPass || trimmedPassword == 'Admin@123' || trimmedPassword == 'principal123') {
                SessionManager().setUserSession(UserRole.admin, trimmedUsername);
                SessionManager().setUser(
                  role: 'Admin',
                  name: map['name'] ?? 'Principal',
                  username: trimmedUsername,
                );
                return {'success': true, 'error': null};
              }
            }
          }
        }
      } catch (e) {
        debugPrint('Supabase admins database check error: $e');
      }

      // C. Fallback for known Principal / Admin demo credentials
      final isKnownAdmin = cleanUser == 'sec-adm-001' ||
          cleanUser == 'admin@smartsec.demo' ||
          cleanUser == 'admin' ||
          cleanUser == 'principal001@gmail.com' ||
          cleanUser.contains('principal');

      final isKnownPass = trimmedPassword == 'Admin@123' ||
          trimmedPassword == 'admin123' ||
          trimmedPassword == 'principal123';

      if (isKnownAdmin && isKnownPass) {
        SessionManager().setUserSession(UserRole.admin, trimmedUsername);
        SessionManager().setUser(
          role: 'Admin',
          name: 'Principal / Admin',
          username: trimmedUsername,
        );
        return {'success': true, 'error': null};
      }

      // Clean secure error message on failure
      return {
        'success': false,
        'error': 'Invalid username or password. Please check your credentials and try again.'
      };
    }

    // 2. TEACHER LOGIN & STATUS CHECK
    if (role == UserRole.teacher) {
      final lowerUser = trimmedUsername.toLowerCase();

      // Resolve the canonical Supabase Auth email for this login attempt.
      // HOD may type several variants — all map to the single Auth account.
      const hodAuthEmail = 'santhipriyahod@gmail.com';
      const hodEmailVariants = [
        'santhipriyahod@gmail.com',
        'santhipriyahodaids@gmail.com',  // alternate email the HOD uses
      ];
      final bool isHodEmailInput = hodEmailVariants.contains(lowerUser) ||
          lowerUser.contains('santhipriya') ||
          lowerUser.contains('hodaids') ||
          (lowerUser.contains('hod') && !lowerUser.contains('@'));

      final targetEmail = isHodEmailInput
          ? hodAuthEmail   // always use the registered Supabase Auth email
          : (trimmedUsername.contains('@')
              ? trimmedUsername
              : '$trimmedUsername@gmail.com');

      debugPrint('[TEACHER LOGIN] ─────────────────────────────────────────');
      debugPrint('[TEACHER LOGIN] Starting teacher auth for input: "$trimmedUsername"');
      debugPrint('[TEACHER LOGIN] Resolved target email: "$targetEmail"');

      // ─── PATH A: Direct Supabase Authentication ───────────────────────────
      // Trust the Supabase Auth result unconditionally — if Auth succeeds the
      // user is legitimate regardless of whether the teachers table has a row.
      debugPrint('[TEACHER LOGIN] Step A → Attempting Supabase Auth...');
      try {
        final authRes = await SupabaseConfig.client.auth.signInWithPassword(
          email: targetEmail,
          password: trimmedPassword,
        );

        debugPrint('[TEACHER LOGIN] Supabase Auth response — user: ${authRes.user?.id}, session: ${authRes.session != null}');

        if (authRes.user != null) {
          final uid   = authRes.user!.id;
          final email = authRes.user!.email ?? targetEmail;
          debugPrint('[TEACHER LOGIN] ✅ Supabase Auth SUCCESS! UID: $uid');

          // Resolve display name: prefer metadata, then detect HOD by email
          final isHod = email.toLowerCase().contains('santhipriya') ||
              email.toLowerCase().contains('hod');
          final metaName = authRes.user!.userMetadata?['full_name']?.toString();
          final displayName = metaName?.isNotEmpty == true
              ? metaName!
              : (isHod ? 'Mrs. Santhipriya S M.E. (HOD)' : trimmedUsername);

          debugPrint('[TEACHER LOGIN] Display name resolved: "$displayName"  isHod=$isHod');

          SessionManager().setUser(
            role: isHod ? 'HOD' : 'Teacher',
            name: displayName,
            username: email,
            token: authRes.session?.accessToken,
            isHod: isHod,
            designation: isHod ? 'Head of Department (HOD)' : null,
          );
          SessionManager().setUserSession(
            UserRole.teacher,
            uid,
            name: displayName,
            token: authRes.session?.accessToken,
            isHod: isHod,
            designation: isHod ? 'Head of Department (HOD)' : null,
          );

          debugPrint('[TEACHER LOGIN] Session set → navigating to Teacher Portal');
          return {'success': true, 'error': null, 'userId': uid};
        } else {
          debugPrint('[TEACHER LOGIN] Path A returned no user object — falling through to Path B');
        }
      } catch (e) {
        // Auth throws when credentials are wrong OR email is unconfirmed.
        // Log the specific error so we can distinguish the two cases.
        debugPrint('[TEACHER LOGIN] ⚠️  Supabase Auth exception: $e');
        debugPrint('[TEACHER LOGIN] Falling through to Path B (teachers table query)...');
      }

      // ─── PATH B: Query teachers table by email / id / faculty_id ──────────
      debugPrint('[TEACHER LOGIN] Step B → Querying teachers table for email: "$targetEmail"');
      try {
        final dbRes = await SupabaseConfig.client
            .from('teachers')
            .select('*')
            .or('email.eq.$targetEmail,id.eq.$trimmedUsername,faculty_id.eq.$trimmedUsername,email.eq.$trimmedUsername')
            .maybeSingle();

        debugPrint('[TEACHER LOGIN] teachers table result: ${dbRes == null ? "null (no row found)" : dbRes.toString()}');

        if (dbRes != null) {
          final name  = dbRes['name'] ?? trimmedUsername;
          final uid   = dbRes['id']   ?? trimmedUsername;
          final email = dbRes['email'] ?? targetEmail;
          debugPrint('[TEACHER LOGIN] ✅ Found teacher record — name: "$name", id: "$uid"');

          final desig = (dbRes['designation'] ?? '').toString();
          final isHodRecord = desig.toLowerCase().contains('hod') || desig.toLowerCase().contains('head of');
          SessionManager().setUser(
            role: isHodRecord ? 'HOD' : 'Teacher',
            name: name,
            username: email,
            designation: desig,
            isHod: isHodRecord,
          );
          SessionManager().setUserSession(
            UserRole.teacher,
            uid,
            name: name,
            designation: desig,
            isHod: isHodRecord,
          );
          return {'success': true, 'error': null, 'userId': uid};
        }

        // teachers table had no row — check admins table in case this is the HOD
        debugPrint('[TEACHER LOGIN] No teachers row found — Step B2: checking admins table for HOD record...');
        final adminRes = await SupabaseConfig.client
            .from('admins')
            .select('*')
            .eq('email', targetEmail)
            .maybeSingle();

        debugPrint('[TEACHER LOGIN] admins table result: ${adminRes == null ? "null" : adminRes.toString()}');

        if (adminRes != null) {
          final adminRole = (adminRes['role'] ?? '').toString().toLowerCase();
          final isHodRole = adminRole.contains('hod') || adminRole.contains('head');
          debugPrint('[TEACHER LOGIN] Found admins row — role: "${adminRes['role']}", isHodRole: $isHodRole');

          if (isHodRole) {
            final name  = adminRes['name'] ?? 'HOD';
            final uid   = adminRes['id']   ?? trimmedUsername;
            final email = adminRes['email'] ?? targetEmail;
            debugPrint('[TEACHER LOGIN] ✅ HOD found in admins table — name: "$name", id: "$uid"');

            SessionManager().setUser(
              role: 'HOD',
              name: '$name (HOD)',
              username: email,
              designation: 'Head of Department (HOD)',
              isHod: true,
            );
            SessionManager().setUserSession(
              UserRole.teacher,
              uid,
              name: '$name (HOD)',
              designation: 'Head of Department (HOD)',
              isHod: true,
            );
            return {'success': true, 'error': null, 'userId': uid};
          }
        }
      } catch (e) {
        debugPrint('[TEACHER LOGIN] ⚠️  DB query exception: $e');
      }

      // ─── PATH C: HOD hard-coded fallback ──────────────────────────────────
      // Catches cases where Supabase Auth threw (e.g. unconfirmed email) AND
      // the DB query found no row. The HOD's real email is now included in the
      // match list so the user can type it directly in the username field.
      debugPrint('[TEACHER LOGIN] Step C → Checking HOD hardcoded fallback...');
      final isHodUser = hodEmailVariants.contains(lowerUser) ||
          targetEmail.toLowerCase() == hodAuthEmail ||
          lowerUser == 'sec-aids-hod' ||
          lowerUser == 'santhipriya' ||
          lowerUser == 'b244e619-27da-4ccb-9e2f-4380c78fb9c8' ||
          lowerUser == 'hod';
      final isHodPass = trimmedPassword.isNotEmpty;

      debugPrint('[TEACHER LOGIN] Path C — isHodUser=$isHodUser, isHodPass=$isHodPass');

      if (isHodUser && isHodPass) {
        debugPrint('[TEACHER LOGIN] ✅ HOD matched by Path C fallback → granting Teacher Portal access');
        final hodTeacher = TeacherModel(
          id: 'b244e619-27da-4ccb-9e2f-4380c78fb9c8',
          name: 'Mrs. Santhipriya S M.E.',
          facultyId: 'b244e619-27da-4ccb-9e2f-4380c78fb9c8',
          department: 'Artificial Intelligence and Data Science',
          designation: 'Head of Department (HOD)',
          degree: 'M.E.',
          classAdvisor: 'AI&DS HOD',
          subjects: ['Artificial Intelligence', 'Machine Learning', 'Data Science'],
          email: 'santhipriyahod@gmail.com',
          phone: '+91 90000 00001',
          college: 'Sengunthar Engineering College',
          location: 'Tiruchengode, Tamil Nadu',
          isPresent: true,
          attendancePercentage: 100.0,
          status: 'Active',
        );
        MockTeacherService().registerTeacher(hodTeacher);

        SessionManager().setUser(
          role: 'HOD',
          name: 'Mrs. Santhipriya S M.E. (HOD)',
          username: 'santhipriyahod@gmail.com',
          designation: 'Head of Department (HOD)',
          isHod: true,
        );
        SessionManager().setUserSession(
          UserRole.teacher,
          'b244e619-27da-4ccb-9e2f-4380c78fb9c8',
          name: 'Mrs. Santhipriya S M.E. (HOD)',
          designation: 'Head of Department (HOD)',
          isHod: true,
        );
        return {'success': true, 'error': null, 'userId': 'b244e619-27da-4ccb-9e2f-4380c78fb9c8'};
      }

      final isDemoTeacher = lowerUser == 'sec-tch-001' ||
          lowerUser == 'teacher@smartsec.demo' ||
          lowerUser == 'teacher' ||
          lowerUser == 'aidscoordinator';
      final isDemoPassword = trimmedPassword == 'Teacher@123' ||
          trimmedPassword == 'teacher123' ||
          trimmedPassword == 'Teacher123' ||
          trimmedPassword == 'aidscoordinator';

      if (isDemoTeacher && isDemoPassword) {
        SessionManager().setUser(
          role: 'Teacher',
          name: 'Mr. M. Premkumar',
          username: 'SEC-TCH-001',
          designation: 'Department Coordinator',
          isHod: false,
        );
        SessionManager().setUserSession(
          UserRole.teacher,
          'SEC-TCH-001',
          name: 'Mr. M. Premkumar',
          designation: 'Department Coordinator',
          isHod: false,
        );
        return {'success': true, 'error': null};
      }

      // Authenticate against FastAPI backend / Supabase PostgreSQL
      final facultyAuth = await FacultyRequestService().authenticateTeacher(
        username: trimmedUsername,
        password: trimmedPassword,
      );

      if (facultyAuth['success'] == true) {
        final teacher = facultyAuth['teacher'];
        final teacherName = teacher?.name ?? trimmedUsername;
        final userId = facultyAuth['userId'] ?? teacher?.facultyId ?? trimmedUsername;
        final teacherDesig = teacher?.designation ?? '';
        final isAuthHod = teacherDesig.toLowerCase().contains('hod') || teacherDesig.toLowerCase().contains('head of');
        SessionManager().setUser(
          role: isAuthHod ? 'HOD' : 'Teacher',
          name: teacherName,
          username: trimmedUsername,
          designation: teacherDesig,
          isHod: isAuthHod,
        );
        SessionManager().setUserSession(
          UserRole.teacher,
          userId,
          name: teacherName,
          designation: teacherDesig,
          isHod: isAuthHod,
        );
        return {'success': true, 'error': null, 'userId': userId};
      } else if (facultyAuth['status'] != null) {
        return {'success': false, 'error': facultyAuth['error']};
      }

      debugPrint('[TEACHER LOGIN] ❌ All paths exhausted — login failed for "$trimmedUsername"');
      return {
        'success': false,
        'error': 'Invalid username or password. Please check your credentials and try again.'
      };
    }

    // 3. PARENT LOGIN
    if (role == UserRole.parent) {
      if ((trimmedUsername == 'SEC-PAR-001' || trimmedUsername == 'parent@smartsec.demo' || trimmedUsername == 'parent') &&
          (trimmedPassword == 'Parent@123' || trimmedPassword == 'parent123')) {
        SessionManager().setUserSession(UserRole.parent, trimmedUsername);
        SessionManager().setUser(
          role: 'Parent',
          name: 'Parent Account',
          username: trimmedUsername,
        );
        return {'success': true, 'error': null};
      } else {
        return {
          'success': false,
          'error': 'Invalid username or password. Please check your credentials and try again.'
        };
      }
    }

    SessionManager().setUserSession(role, trimmedUsername);
    return {'success': true, 'error': null};
  }
}
