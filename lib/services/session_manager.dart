import '../features/authentication/data/mock_auth_service.dart';

class SessionManager {
  static final SessionManager _instance = SessionManager._internal();
  factory SessionManager() => _instance;
  SessionManager._internal();

  UserRole? _currentRole;
  String? _currentUserId;
  String? _userName;
  String? _token;
  String? _roleString;
  String? _designation;
  String? _department;
  bool _isHod = false;

  UserRole? get currentRole => _currentRole;
  String? get currentUserId => _currentUserId;
  String? get userName => _userName;
  String? get token => _token;
  String? get designation => _designation;
  String? get department => _department;
  bool get isLoggedIn => _currentRole != null;

  bool get isHod =>
      _isHod ||
      (_roleString?.toLowerCase() == 'hod') ||
      (_designation?.toLowerCase().contains('hod') ?? false) ||
      (_designation?.toLowerCase().contains('head of') ?? false) ||
      (_userName?.toLowerCase().contains('(hod)') ?? false) ||
      (_currentUserId?.toLowerCase().contains('hod') ?? false) ||
      (_currentUserId?.toLowerCase().contains('santhipriya') ?? false);

  void setHod(bool val) {
    _isHod = val;
  }

  void setUserSession(
    UserRole role,
    String userId, {
    String? name,
    String? token,
    String? designation,
    bool? isHod,
  }) {
    _currentRole = role;
    _currentUserId = userId;
    if (name != null) _userName = name;
    if (token != null) _token = token;
    if (designation != null) _designation = designation;
    if (isHod != null) {
      _isHod = isHod;
    } else if (designation != null &&
        (designation.toLowerCase().contains('hod') ||
            designation.toLowerCase().contains('head of'))) {
      _isHod = true;
    }
  }

  void setUser({
    required String role,
    required String name,
    required String username,
    String? token,
    String? designation,
    String? department,
    bool? isHod,
  }) {
    _roleString = role;
    _designation = designation;
    _department = department;

    UserRole parsedRole = UserRole.teacher;
    switch (role.toLowerCase()) {
      case 'admin':
        parsedRole = UserRole.admin;
        break;
      case 'student':
        parsedRole = UserRole.student;
        break;
      case 'parent':
        parsedRole = UserRole.parent;
        break;
      default:
        parsedRole = UserRole.teacher;
    }
    _currentRole = parsedRole;
    _currentUserId = username;
    _userName = name;
    if (token != null) _token = token;

    final lowerRole = role.toLowerCase();
    final lowerName = name.toLowerCase();
    final lowerUser = username.toLowerCase();
    final lowerDesig = (designation ?? '').toLowerCase();

    _isHod = (isHod == true) ||
        lowerRole == 'hod' ||
        lowerDesig.contains('hod') ||
        lowerDesig.contains('head of') ||
        lowerName.contains('(hod)') ||
        lowerUser.contains('hod') ||
        lowerUser.contains('santhipriya');
  }

  void clearSession() {
    _currentRole = null;
    _currentUserId = null;
    _userName = null;
    _token = null;
    _roleString = null;
    _designation = null;
    _department = null;
    _isHod = false;
  }

  bool canAccessAdminRoutes() {
    return _currentRole == UserRole.admin;
  }

  bool canAccessFacultyRequests() {
    return canAccessAdminRoutes() || isHod;
  }

  bool canAccessStudentRoutes() {
    return _currentRole == UserRole.student || _currentRole == UserRole.admin;
  }

  bool canAccessTeacherRoutes() {
    return _currentRole == UserRole.teacher || _currentRole == UserRole.admin;
  }

  bool canAccessParentRoutes() {
    return _currentRole == UserRole.parent || _currentRole == UserRole.admin;
  }
}
