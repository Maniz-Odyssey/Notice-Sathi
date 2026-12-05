import 'dart:convert';

import 'package:flutter/services.dart';

import 'device_store.dart';
import 'gemini_service.dart';
import 'notice_engine.dart';

class OfflineNoticeEngine extends NoticeEngine {
  @override
  Future<String> generate(String prompt, GeminiAttachment? attachment) async {
    if (attachment != null) {
      throw const NoticeFailure(
        'Offline analysis supports pasted notice text.',
      );
    }
    try {
      return await DeviceStore.channel.invokeMethod<String>('modelGenerate', {
            'prompt': prompt,
            'schema': jsonEncode(NoticeDraft.schema),
          }) ??
          '';
    } on PlatformException catch (error) {
      throw NoticeFailure(
        error.message ?? 'Gemma could not run on this device.',
      );
    }
  }
}
