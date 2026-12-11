/// Where the app finds the api Worker. Production by default; point it at
/// `pnpm dev` with `--dart-define=API_BASE=http://<host>:8787/api/v1`.
final apiBase = Uri.parse(
  const String.fromEnvironment(
    'API_BASE',
    defaultValue: 'https://day30.build40for40.com/api/v1',
  ),
);

/// The shared 40 for 40 AuthKit application's production client. Client ids
/// are public.
const workosClientId = 'client_01M6E5ZDQ9XBYYE28XYN7H3XTJ';

const authCallbackScheme = 'day30';
final authRedirectUri = Uri.parse('$authCallbackScheme://auth/callback');

final workosApiBase = Uri.parse('https://api.workos.com');
