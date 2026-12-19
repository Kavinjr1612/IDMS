import 'dart:io';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Translates technical Supabase / network / SQL exceptions into plain-English messages.
String friendlyErrorMessage(Object error) {
  if (error is SocketException) {
    return 'No internet connection. Please check your Wi-Fi or mobile data.';
  }

  final raw = error.toString();
  final lower = raw.toLowerCase();

  if (error is AuthException) {
    if (lower.contains('invalid login credentials') ||
        lower.contains('invalid_credentials')) {
      return 'Incorrect email or password. Please check and try again.';
    }
    if (lower.contains('email not confirmed')) {
      return 'Your account email is not confirmed yet.';
    }
    if (lower.contains('too many requests') || lower.contains('rate limit')) {
      return 'Too many login attempts. Please wait a minute and try again.';
    }
    if (lower.contains('network') || lower.contains('socket') || lower.contains('failed host')) {
      return 'Unable to reach server. Please check your internet connection.';
    }
    return error.message.isNotEmpty
        ? error.message
        : 'Sign in failed. Please check your email and password.';
  }

  if (error is PostgrestException) {
    if (lower.contains('jwt expired') || lower.contains('invalid jwt')) {
      return 'Your session expired. Please sign out and sign in again.';
    }
    if (lower.contains('row-level security') || lower.contains('permission denied')) {
      return 'You do not have permission for this action.';
    }
    if (lower.contains('assigned beat')) {
      return 'This shop is outside your assigned beat.';
    }
    if (error.message.isNotEmpty) {
      return error.message;
    }
  }

  if (lower.contains('socketexception') ||
      lower.contains('failed host lookup') ||
      lower.contains('connection refused') ||
      lower.contains('connection reset') ||
      lower.contains('timed out') ||
      lower.contains('clientexception')) {
    return 'No internet connection. Your data stays safe offline and will sync later.';
  }

  if (lower.contains('invalid login credentials')) {
    return 'Incorrect email or password. Please check and try again.';
  }

  // Strip Dart/SDK exception class prefixes if fallback is used
  return raw
      .replaceFirst(RegExp(r'^Exception:\s*'), '')
      .replaceFirst(RegExp(r'^AuthApiException\([^)]*\)\s*'), '')
      .trim();
}
