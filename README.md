<img src="assets/icon.svg" width="64" height="64" alt="">

# Fitness App (Flutter)

Flutter port of the React Native fitness app, backed by Supabase.

## Run

```
flutter pub get
flutter run -d chrome                                   # fake data, no setup
flutter run -d chrome --dart-define-from-file=env.json  # real Supabase
```

Copy `env.example.json` to `env.json` and fill in the project URL and **publishable** key.
`env.json` is gitignored. Never put the `secret` or `service_role` key in the app.

Test logins (fake data and the practice database): `john@seed.test`, `jane@seed.test`,
`mika@seed.test`, `carlos@seed.test`, `ana@seed.test`. Password: `Password123!`

## Structure

```
lib/domain/        models and repository interfaces (what the UI depends on)
lib/data/fake/     in-memory repositories with seed data
lib/data/supabase/ real repositories
lib/app/           providers.dart picks fake vs real; app shell
lib/ui/theme/      app_theme.dart: ALL colors, fonts, radii, spacing
lib/ui/widgets/    shared widgets (read only from the theme)
lib/ui/screens/    the 6 screens + Profile
```

Restyling the app means editing `lib/ui/theme/app_theme.dart` and `lib/ui/widgets/shared_widgets.dart`.

## Database

The app targets the shared Supabase project as documented in the React Native repo's
`database/DATABASE.md` (checked 2026-12-02): `users` (id, username, created_at),
`user_body_metrics` (not used), `plan_exercises` with `rest` and a required `equipment_id`,
`workout_logs` pointing at `plan_exercise_id` (not exercise/plan ids), and `saved_plans` with an id.
Plans are saved through the `create_plan_with_exercises` RPC (two-insert fallback if it is missing).
`env.json` must point at the shared project: a practice project with the old schema will not work.

Not in the database, so not in the app: weight and volume per set (kept on screen only), plan description, save counts.

```
flutter analyze
flutter test
```
