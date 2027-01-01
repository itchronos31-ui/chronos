import 'package:flutter/foundation.dart';

/// Supabase connection settings. The key may be the project's legacy "anon" key or its
/// newer "publishable" key (Settings -> API); both are safe to ship in the app.
///
/// Either edit the defaults below, or pass them at build time:
///   flutter build apk --dart-define=SUPABASE_URL=https://xyz.supabase.co \
///                     --dart-define=SUPABASE_ANON_KEY=eyJ...
class AppConfig {
  /// Demo logins (sample data, no password): debug builds only, unless built with
  /// --dart-define=CHRONOS_DEMO=true.
  static const showDemo = kDebugMode || bool.fromEnvironment('CHRONOS_DEMO');

  static const supabaseUrl = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: 'https://yxofthmildhbgoxbnfva.supabase.co',
  );
  static const supabaseAnonKey = String.fromEnvironment(
    'SUPABASE_ANON_KEY',
    defaultValue:
        'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Inl4b2Z0aG1pbGRoYmdveGJuZnZhIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTg3MzgwNzYsImV4cCI6MjExNDMxNDA3Nn0.AC7jm3j_5TeT5lmL18lq4VLRb4GcgExVVWADprutUew',
  );

  /// Usernames log in as `username@emailDomain`. Must match CHRONOS_EMAIL_DOMAIN in the
  /// admin-users Edge Function (default "chronos.local"). No email is ever sent there.
  static const emailDomain = String.fromEnvironment(
    'CHRONOS_EMAIL_DOMAIN',
    defaultValue: 'chronos.local',
  );

  static bool get isConfigured =>
      !supabaseUrl.contains('YOUR-PROJECT-REF') &&
      !supabaseAnonKey.startsWith('YOUR-');
}
