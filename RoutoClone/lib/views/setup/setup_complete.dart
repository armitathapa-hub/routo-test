import 'package:flutter/material.dart';

import 'package:routo/core/theme/app_colors.dart';
import 'package:routo/core/utils/ui_helpers.dart';
import 'package:routo/models/student_profile.dart';
import 'package:routo/services/api_service.dart';
import 'package:routo/views/dashboard/dashboard.dart';
import 'package:routo/views/widgets/heading.dart';
import 'package:routo/views/widgets/primary_action.dart';
import 'package:routo/views/widgets/screen.dart';

class SetupComplete extends StatefulWidget {
  const SetupComplete({super.key, required this.profile});
  final StudentProfile profile;

  @override
  State<SetupComplete> createState() => _SetupCompleteState();
}

class _SetupCompleteState extends State<SetupComplete> {
  bool saving = false;

  Map<String, dynamic> _registrationPayload(StudentProfile p) {
    final journey = p.journey!;
    final profile = <String, dynamic>{
      'full_name': p.name,
      'age': p.age,
      'gender': p.gender,
      'section': p.section,
      'university': 'Patan College',
      'is_driver': p.driver,
    };
    final journeyData = <String, dynamic>{
      'origin': journey.pickup,
      'destination': journey.destination,
      'departure_time': journey.departure.toUtc().toIso8601String(),
      'preference': journey.preference,
      'latitude': journey.latitude,
      'longitude': journey.longitude,
    };
    final payload = <String, dynamic>{'profile': profile, 'journey': journeyData};
    if (p.driver) {
      payload['vehicle'] = {
        'vehicle_type': p.vehicle.toLowerCase(),
        'model': p.model,
        'vehicle_number': p.vehicleNumber,
        'capacity': p.capacity,
      };
      // Local device file paths are not public URLs. Document uploads need a
      // separate Cloudinary upload step; only document numbers are saved here.
      payload['verification'] = {
        'license_number': p.licenseNumber,
        'citizenship_number': p.citizenshipNumber,
        'license_image_urls': <String>[],
        'citizenship_image_urls': <String>[],
      };
    }
    return payload;
  }

  Future<void> saveAndContinue() async {
    if (saving) return;
    setState(() => saving = true);
    try {
      await ApiService.instance.saveRegistration(_registrationPayload(widget.profile));
      if (widget.profile.photo != null) {
        try {
          await ApiService.instance.uploadProfileImage(widget.profile.photo!);
        } catch (imageError) {
          if (mounted) notice(context, 'Profile saved, but photo upload failed: ${imageError.toString().replaceFirst('Exception: ', '')}');
        }
      }
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute<void>(builder: (_) => Dashboard(profile: widget.profile)),
            (route) => route.isFirst,
      );
    } catch (e) {
      if (mounted) notice(context, 'Could not save your profile: ${e.toString().replaceFirst('Exception: ', '')}');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    child: Screen(
      children: [
        const SizedBox(height: 30),
        const Icon(Icons.check_circle, color: forest, size: 104),
        const SizedBox(height: 24),
        const Heading('You’re all set!', 'Your profile and journey are ready.', forest, true),
        Image.asset('assets/setup-campus.webp', height: 220, fit: BoxFit.contain),
        PrimaryAction(saving ? 'Saving to Routo...' : 'Continue to Routo', saveAndContinue),
      ],
    ),
  );
}



