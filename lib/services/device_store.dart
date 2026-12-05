import 'dart:convert';

import 'package:flutter/services.dart';

import 'gemini_service.dart';

class DeviceStore {
  const DeviceStore();
  static const channel = MethodChannel('notice_saathi/device');

  Future<String?> read(String name) =>
      channel.invokeMethod<String>('read', name);

  Future<void> write(String name, String? value) =>
      channel.invokeMethod<void>('write', {'name': name, 'value': value});

  Future<GeminiAttachment?> pickNotice() async {
    final result = await channel.invokeMapMethod<String, Object>('pickNotice');
    if (result == null) return null;
    return GeminiAttachment(
      bytes: result['bytes']! as Uint8List,
      localId: result['localId'] as String?,
      mimeType: result['mimeType']! as String,
    );
  }

  Future<Uint8List?> readPhoto(String id) =>
      channel.invokeMethod<Uint8List>('readPhoto', id);

  Future<void> share(String text) => channel.invokeMethod<void>('share', text);

  Future<void> openKeyPage() => channel.invokeMethod<void>('openKeyPage');

  Future<void> addCalendarReminder({
    required String title,
    String? description,
    String? location,
    int? beginTimeMillis,
    int? endTimeMillis,
  }) => channel.invokeMethod<void>('addCalendarReminder', {
    'title': title,
    'description': description,
    'location': location,
    'beginTimeMillis': beginTimeMillis,
    'endTimeMillis': endTimeMillis,
  });

  Future<Map<String, dynamic>> settings() async {
    final stored = await read('settings');
    return stored == null ? {} : jsonDecode(stored) as Map<String, dynamic>;
  }
}
