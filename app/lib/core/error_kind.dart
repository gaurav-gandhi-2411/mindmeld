import 'package:firebase_core/firebase_core.dart' show FirebaseException;

/// What may be printed about a failure: a Firebase error's code, otherwise the type's name. Never
/// the error's own text, which can name paths, and so an account, a group or an invite code.
String errorKind(Object error) =>
    error is FirebaseException ? error.code : error.runtimeType.toString();
