/// Real repositories backed by Supabase. Table and column names match the
/// live schema (users, plans, plan_exercises, exercises, saved_plans, workout_logs).
library;

import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../domain/models/enums.dart';
import '../../domain/models/models.dart';
import '../../domain/repositories/repositories.dart';

/// Joins plans -> users through plans.creator_id. The explicit hint avoids
/// PGRST201 ("more than one relationship") when saved_plans is also embedded.
const _planCols =
    'id,title,difficulty,duration_weeks,is_public,created_at,'
    'category,creator_id,users!plans_creator_id_fkey(username)';

/// Turns any error into a message that is safe to show to the user.
AppException friendlyError(Object e) {
  if (e is AppException) return e;
  if (e is AuthException) {
    final m = e.message.toLowerCase();
    if (m.contains('invalid login') || m.contains('invalid credentials')) {
      return AppException('Wrong email or password.');
    }
    if (m.contains('not confirmed')) {
      return AppException('Confirm your email first, then log in.');
    }
    if (m.contains('already registered') || m.contains('already been')) {
      return AppException('That email is already registered.');
    }
    if (m.contains('missing email') ||
        m.contains('missing password') ||
        m.contains('anonymous')) {
      return AppException('Enter your email and password.');
    }
    if (m.contains('password') && m.contains('characters')) {
      return AppException('Password is too short.');
    }
    if (m.contains('valid email') || m.contains('invalid email')) {
      return AppException('Enter a valid email address.');
    }
    if (m.contains('rate limit') || m.contains('too many')) {
      return AppException('Too many attempts. Wait a minute and try again.');
    }
    return AppException('Could not sign in. Try again.');
  }
  if (e is PostgrestException) {
    if (e.code == '42501') {
      return AppException("You don't have permission to do that.");
    }
    if (e.code == '23505') return AppException('That already exists.');
    if (e.code == '23503') {
      return AppException('That item is no longer available.');
    }
    return AppException('Could not reach the database. Try again.');
  }
  final s = e.toString().toLowerCase();
  if (s.contains('socket') ||
      s.contains('clientexception') ||
      s.contains('failed host lookup') ||
      s.contains('network')) {
    return AppException('No internet connection.');
  }
  return AppException('Something went wrong. Try again.');
}

String _date(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

class SupabaseAuthRepository implements AuthRepository {
  SupabaseAuthRepository(this._c);
  final SupabaseClient _c;

  @override
  String? get currentUserId => _c.auth.currentUser?.id;

  @override
  String? get currentUserEmail => _c.auth.currentUser?.email;

  @override
  Stream<String?> authStateChanges() async* {
    yield _c.auth.currentSession?.user.id;
    await for (final s in _c.auth.onAuthStateChange) {
      yield s.session?.user.id;
    }
  }

  @override
  Future<void> signIn({required String email, required String password}) async {
    try {
      await _c.auth.signInWithPassword(email: email.trim(), password: password);
      await _ensureProfile();
    } catch (e) {
      throw friendlyError(e);
    }
  }

  @override
  Future<SignUpResult> signUp({
    required String email,
    required String password,
    required String username,
  }) async {
    try {
      final res = await _c.auth.signUp(
        email: email.trim(),
        password: password,
        // Kept in user metadata so the profile row can be created on first
        // login when email confirmation delays the session.
        data: {'username': username},
      );
      if (res.session == null) return SignUpResult.confirmEmail;
      await _ensureProfile();
      return SignUpResult.signedIn;
    } catch (e) {
      throw friendlyError(e);
    }
  }

  /// public.users has no trigger, so the app inserts the profile row itself.
  Future<void> _ensureProfile() async {
    final user = _c.auth.currentUser;
    if (user == null) return;
    final row = await _c
        .from('users')
        .select('id')
        .eq('id', user.id)
        .maybeSingle();
    if (row != null) return;
    final m = user.userMetadata ?? {};
    final name = m['username'] as String?;
    if (name == null) return;
    await _c.from('users').insert({'id': user.id, 'username': name});
  }

  @override
  Future<void> signOut() async {
    try {
      await _c.auth.signOut();
    } catch (e) {
      throw friendlyError(e);
    }
  }

  @override
  Future<AppUser?> getProfile() async {
    try {
      final id = currentUserId;
      if (id == null) return null;
      final row = await _c
          .from('users')
          .select('id,username,created_at')
          .eq('id', id)
          .maybeSingle();
      return row == null ? null : AppUser.fromJson(row);
    } catch (e) {
      throw friendlyError(e);
    }
  }
}

class SupabasePlanRepository implements PlanRepository {
  SupabasePlanRepository(this._c);
  final SupabaseClient _c;

  String get _uid {
    final id = _c.auth.currentUser?.id;
    if (id == null) throw AppException('Please log in first.');
    return id;
  }

  @override
  Future<List<Plan>> getPlans({Category? category}) async {
    try {
      // Public plans plus your own. The server currently lets everyone read
      // private plans, so this filter is what keeps them hidden.
      var q = _c
          .from('plans')
          .select(_planCols)
          .or('is_public.eq.true,creator_id.eq.$_uid');
      if (category != null) q = q.eq('category', category.db);
      final rows = await q.order('created_at', ascending: false).order('id');
      return rows.map(Plan.fromJson).toList();
    } catch (e) {
      throw friendlyError(e);
    }
  }

  @override
  Future<List<Plan>> getSavedPlans() async {
    try {
      final rows = await _c
          .from('saved_plans')
          .select('plans!inner($_planCols)')
          .eq('user_id', _uid);
      return rows
          .map((r) => Plan.fromJson(r['plans'] as Map<String, dynamic>))
          .toList();
    } catch (e) {
      throw friendlyError(e);
    }
  }

  @override
  Future<List<PlanExercise>> getPlanExercises(int planId) async {
    try {
      final rows = await _c
          .from('plan_exercises')
          .select(
            'id,sets,reps,rest,day_of_week,sort_order,'
            'exercises!inner(id,name,primary_muscle_group),'
            'equipments!inner(id,name)',
          )
          .eq('plan_id', planId)
          .order('day_of_week')
          .order('sort_order');
      return rows.map(PlanExercise.fromJson).toList();
    } catch (e) {
      throw friendlyError(e);
    }
  }

  @override
  Future<List<Exercise>> getExercises() async {
    try {
      final rows = await _c
          .from('exercises')
          .select('id,name,primary_muscle_group')
          .order('name');
      return rows.map(Exercise.fromJson).toList();
    } catch (e) {
      throw friendlyError(e);
    }
  }

  @override
  Future<List<Equipment>> getEquipments() async {
    try {
      final rows = await _c.from('equipments').select('id,name').order('name');
      return rows.map(Equipment.fromJson).toList();
    } catch (e) {
      throw friendlyError(e);
    }
  }

  Map<String, dynamic> _planJson(NewPlan plan) => {
    // creator_id and created_at default on the server.
    'title': plan.title,
    'duration_weeks': plan.durationWeeks,
    'difficulty': plan.difficulty.db,
    'category': plan.category.db,
    'is_public': plan.isPublic,
  };

  List<Map<String, dynamic>> _exercisesJson(NewPlan plan) => [
    for (var i = 0; i < plan.exercises.length; i++)
      {
        'exercise_id': plan.exercises[i].exerciseId,
        'equipment_id': plan.exercises[i].equipmentId,
        'day_of_week': plan.exercises[i].dayOfWeek,
        'sort_order': i + 1,
        'sets': plan.exercises[i].sets,
        'reps': plan.exercises[i].reps,
        'rest': plan.exercises[i].restSeconds,
      },
  ];

  /// Saves the plan and its exercises in one transaction through the
  /// `create_plan_with_exercises` database function, so a failure cannot leave
  /// an empty plan behind. If the function is missing, falls back to two inserts.
  @override
  Future<int> createPlan(NewPlan plan) async {
    try {
      try {
        final id = await _c.rpc(
          'create_plan_with_exercises',
          params: {
            'p_plan': _planJson(plan),
            'p_exercises': _exercisesJson(plan),
          },
        );
        return (id as num).toInt();
      } on PostgrestException catch (e) {
        if (e.code != 'PGRST202') rethrow; // function not found
      }
      final created = await _c
          .from('plans')
          .insert(_planJson(plan))
          .select('id')
          .single();
      final id = (created['id'] as num).toInt();
      try {
        await _c.from('plan_exercises').insert([
          for (final row in _exercisesJson(plan)) {...row, 'plan_id': id},
        ]);
      } catch (_) {
        await _c.from('plans').delete().eq('id', id); // undo the empty plan
        rethrow;
      }
      return id;
    } catch (e) {
      throw friendlyError(e);
    }
  }

  @override
  Future<void> savePlan(int planId) async {
    try {
      await _c.from('saved_plans').insert({
        'plan_id': planId,
      }); // user_id defaults to auth.uid()
    } catch (e) {
      throw friendlyError(e);
    }
  }

  @override
  Future<void> unsavePlan(int planId) async {
    try {
      final uid = _uid;
      final deleted = await _c
          .from('saved_plans')
          .delete()
          .eq('user_id', uid)
          .eq('plan_id', planId)
          .select('plan_id');
      if (deleted.isNotEmpty) return;
      final remaining = await _c
          .from('saved_plans')
          .select('plan_id')
          .eq('user_id', uid)
          .eq('plan_id', planId)
          .limit(1);
      if (remaining.isNotEmpty) {
        throw AppException(
          'The server did not allow removing this saved plan.',
        );
      }
    } catch (e) {
      throw friendlyError(e);
    }
  }
}

class SupabaseWorkoutRepository implements WorkoutRepository {
  SupabaseWorkoutRepository(this._c);
  final SupabaseClient _c;

  @override
  Future<void> logWorkout(List<NewWorkoutLog> logs) async {
    final uid = _c.auth.currentUser?.id;
    if (uid == null) throw AppException('Please log in first.');
    List<Map<String, dynamic>> rows({required bool withWeight}) => [
      for (final l in logs)
        {
          'user_id': uid, // also the server default; RLS checks it
          'plan_exercise_id': l.planExerciseId,
          if (l.substituteEquipmentId != null)
            'subtitute_equipment_id': l.substituteEquipmentId,
          'logged_at': _date(DateTime.now()),
          'total_sets_done': l.setsDone,
          'total_reps_done': l.repsDone,
          if (withWeight && l.maxWeightKg != null)
            'max_weight_kg': l.maxWeightKg,
          if (withWeight && l.totalVolumeKg != null)
            'total_volume_kg': l.totalVolumeKg,
        },
    ];
    try {
      try {
        await _c.from('workout_logs').insert(rows(withWeight: true));
      } on PostgrestException catch (e) {
        // A database without the weight columns still gets the log.
        if (e.code != 'PGRST204' && e.code != '42703') rethrow;
        await _c.from('workout_logs').insert(rows(withWeight: false));
      }
    } on PostgrestException catch (e) {
      throw friendlyError(e);
    } catch (e) {
      throw friendlyError(e);
    }
  }

  @override
  Future<List<WorkoutLog>> getRecentLogs({int limit = 5}) async {
    try {
      final uid = _c.auth.currentUser?.id;
      if (uid == null) return [];
      final rows = await _c
          .from('workout_logs')
          .select(
            'id,plan_exercise_id,logged_at,total_sets_done,total_reps_done,'
            'plan_exercises(plan_id,exercises(name))',
          )
          .eq('user_id', uid)
          .order('logged_at', ascending: false)
          .order('id', ascending: false)
          .limit(limit);
      return rows.map(WorkoutLog.fromJson).toList();
    } catch (e) {
      throw friendlyError(e);
    }
  }
}
