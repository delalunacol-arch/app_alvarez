import 'package:supabase_flutter/supabase_flutter.dart';

bool schemaUnavailable(Object? error) =>
    error is PostgrestException &&
    const {'PGRST202', 'PGRST205', '42P01'}.contains(error.code);
