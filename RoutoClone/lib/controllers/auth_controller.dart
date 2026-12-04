import 'package:firebase_auth/firebase_auth.dart';
import 'package:routo/services/api_service.dart';
import 'package:routo/models/student_profile.dart';
import 'package:routo/models/journey.dart';

/// Firebase authenticates the student; Django creates/loads the MySQL account.
class AuthController {
  AuthController._();
  static final _firebase = FirebaseAuth.instance;
  static final _api = ApiService.instance;

  static String _friendlyError(Object error) {
    if (error is FirebaseAuthException) {
      switch (error.code) {
        case 'email-already-in-use': return 'An account with this email already exists. Please login.';
        case 'invalid-credential':
        case 'wrong-password':
        case 'user-not-found': return 'Incorrect email or password.';
        case 'weak-password': return 'Please choose a stronger password.';
        case 'network-request-failed': return 'Network error. Check your internet connection.';
      }
      return error.message ?? 'Authentication failed.';
    }
    return error.toString().replaceFirst('Exception: ', '');
  }

  static Future<void> register(String email, String password) async {
    try {
      try {
        await _firebase.createUserWithEmailAndPassword(
          email: email.trim(), password: password,
        );
      } on FirebaseAuthException catch (e) {
        // If Firebase creation succeeded previously but the API link failed,
        // let the student retry with the same credentials.
        if (e.code != 'email-already-in-use') rethrow;
        await _firebase.signInWithEmailAndPassword(
          email: email.trim(), password: password,
        );
      }
      if (_firebase.currentUser == null) throw Exception('Firebase account was not created.');
      await _api.linkAccount(); // Creates the RouteUser row in MySQL.
    } catch (e) {
      throw Exception(_friendlyError(e));
    }
  }

  static Future<StudentProfile?> login(String email, String password) async {
    try {
      await _firebase.signInWithEmailAndPassword(email: email.trim(), password: password);
      await _api.linkAccount();
      final status = await _api.getRegistrationStatus();
      if (status['completed'] != true) return null;
      final p = (status['profile'] as Map?)?.cast<String, dynamic>() ?? {};
      final v = (status['vehicle'] as Map?)?.cast<String, dynamic>() ?? {};
      final j = ((status['journey'] ?? status['travel_preference']) as Map?)?.cast<String, dynamic>() ?? {};
      final profile = StudentProfile()
        ..name = (p['full_name'] ?? '').toString()
        ..age = (p['age'] as num?)?.toInt() ?? 18
        ..gender = (p['gender'] ?? '').toString()
        ..section = (p['section'] ?? '').toString()
        ..driver = p['is_driver'] == true
        ..vehicle = (v['vehicle_type'] ?? '').toString()
        ..model = (v['model'] ?? '').toString()
        ..vehicleNumber = (v['vehicle_number'] ?? '').toString()
        ..capacity = (v['capacity'] as num?)?.toInt() ?? 1;
      if (j.isNotEmpty) {
        profile.journey = Journey(
          (j['origin'] ?? '').toString(),
          (j['destination'] ?? '').toString(),
          DateTime.parse(j['departure_time'].toString()).toLocal(),
          (j['preference'] ?? '').toString(),
          latitude: (j['latitude'] as num?)?.toDouble(),
          longitude: (j['longitude'] as num?)?.toDouble(),
        );
      }
      return profile;
    } catch (e) {
      throw Exception(_friendlyError(e));
    }
  }




  static Future<void> signOut() => _firebase.signOut();
  static User? get currentUser => _firebase.currentUser;
}
