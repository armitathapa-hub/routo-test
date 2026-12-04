import 'dart:convert';
import 'dart:typed_data';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

/// HTTP client for the deployed Routo Django REST API.
class ApiService {
  ApiService._();
  static final ApiService instance = ApiService._();

  static const String baseUrl = 'http://127.0.0.1:8000/api';

  Future<Map<String, dynamic>> request(
      String path, {
        String method = 'GET',
        Map<String, dynamic>? body,
      }) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw Exception('Please sign in first.');
    final token = await user.getIdToken();
    final uri = Uri.parse('$baseUrl$path');
    final headers = <String, String>{
      'Accept': 'application/json',
      'Content-Type': 'application/json',
      'Authorization': 'Bearer $token',
    };
    late http.Response response;
    switch (method) {
      case 'POST':
        response = await http.post(uri, headers: headers, body: jsonEncode(body ?? {})).timeout(const Duration(seconds: 35));
        break;
      case 'PATCH':
        response = await http.patch(uri, headers: headers, body: jsonEncode(body ?? {})).timeout(const Duration(seconds: 35));
        break;
      default:
        response = await http.get(uri, headers: headers).timeout(const Duration(seconds: 35));
    }
    dynamic decoded;
    try { decoded = jsonDecode(response.body); } catch (_) { decoded = {'detail': response.body}; }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final message = decoded is Map
          ? (decoded['detail'] ?? decoded['error'] ?? decoded.values.join('\n'))
          : decoded.toString();
      throw Exception(message.toString());
    }
    if (decoded is Map<String, dynamic> && decoded['data'] != null) {
      final payload = decoded['data'];
      if (payload is Map<String, dynamic>) return payload;
      return <String, dynamic>{'data': payload};
    }
    return decoded is Map<String, dynamic> ? decoded : <String, dynamic>{'data': decoded};
  }


  Future<Map<String, dynamic>> linkAccount() => request('/accounts/link/', method: 'POST');
  Future<Map<String, dynamic>> getAccount() => request('/accounts/me/');
  Future<Map<String, dynamic>> getRegistrationStatus() => request('/profiles/registration-status/');
  Future<Map<String, dynamic>> saveRegistration(Map<String, dynamic> data) => request('/profiles/register/', method: 'POST', body: data);

  Future<String> uploadProfileImage(Uint8List bytes) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw Exception('Please sign in first.');
    final token = await user.getIdToken(true);
    final request = http.MultipartRequest('POST', Uri.parse('$baseUrl/profiles/me/image/'));
    request.headers['Authorization'] = 'Bearer $token';
    request.files.add(http.MultipartFile.fromBytes('image', bytes, filename: 'profile.jpg'));
    final streamed = await request.send().timeout(const Duration(seconds: 45));
    final response = await http.Response.fromStream(streamed);
    dynamic decoded;
    try { decoded = jsonDecode(response.body); } catch (_) { decoded = {'detail': response.body}; }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(decoded is Map ? (decoded['detail'] ?? decoded['error'] ?? decoded.values.join('\n')).toString() : decoded.toString());
    }
    if (decoded is Map && decoded['data'] is Map) return (decoded['data']['profile_image'] ?? '').toString();
    return '';
  }

  Future<Map<String, dynamic>> getProfile() => request('/profiles/me/');
  Future<Map<String, dynamic>> updateProfile(Map<String, dynamic> data) => request('/profiles/me/', method: 'PATCH', body: data);
  Future<Map<String, dynamic>> getJourneys() => request('/journeys/');
  Future<Map<String, dynamic>> createJourney(Map<String, dynamic> data) => request('/journeys/', method: 'POST', body: data);
  Future<Map<String, dynamic>> getMyRideRequests() => request('/ride-requests/mine/');
  Future<Map<String, dynamic>> createRideRequest(int journeyId, {int seats = 1}) => request('/ride-requests/', method: 'POST', body: {'journey': journeyId, 'seats_requested': seats});
  Future<Map<String, dynamic>> getMatches() => request('/matches/');
}
