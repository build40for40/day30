/// Where the app finds the api Worker. Production by default; point it at
/// `npm run dev` with `--dart-define=API_BASE=http://<host>:8787/day30/api/v1`.
final apiBase = Uri.parse(
  const String.fromEnvironment(
    'API_BASE',
    defaultValue: 'https://build40for40.com/day30/api/v1',
  ),
);
