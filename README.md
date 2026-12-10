# Uso de Claude

App de macOS que muestra los límites de 5h y 7d de tus cuentas de Claude Code. Trae una tarjeta en el escritorio de cada pantalla y un widget para el escritorio o el Centro de notificaciones.

## Requisitos

- macOS 14 o superior, Mac con Apple Silicon.
- Xcode, con tu Apple ID agregado en Xcode > Settings > Accounts. El Personal Team gratis alcanza.
- `brew install xcodegen jq`

## Instalar

```bash
./install.sh
```

La primera vez crea `~/.config/claude-usage/config.json` y se detiene. Complétalo y vuelve a correrlo:

```json
{
  "teamId": "ABCDE12345",
  "accounts": [
    { "profile": "claude", "name": "Personal" },
    { "profile": "claude-work", "name": "Trabajo" }
  ]
}
```

- `teamId` es tu equipo de Xcode. Si lo dejas vacío, el instalador lista los que tienes. Usa tu Personal Team, no el de la empresa.
- `profile` es la carpeta de configuración de Claude Code: `claude` es `~/.claude`, `claude-work` es `~/.claude-work`.

El instalador también instala el mod `usage-alerts` en cada perfil de la lista, salvo en los que ya lo tienen. Si agregas una cuenta nueva, corre `./install.sh` otra vez para que la cuente.

Las cuentas se pueden cambiar sin reinstalar la app. La app relee el archivo cada minuto.

Para el widget: clic derecho en el escritorio > Editar widgets > busca "Uso de Claude".

## Varias cuentas

Cada cuenta de Claude es una carpeta de configuración distinta. `~/.claude` es la de siempre, y para las demás creas otra carpeta y entras con ella:

```bash
CLAUDE_CONFIG_DIR=~/.claude-work claude
```

Dentro corres `/login` con la otra cuenta. Para no escribirlo cada vez, sirve un alias en `~/.zshrc`:

```bash
alias claude-work='CLAUDE_CONFIG_DIR=~/.claude-work claude'
```

Después agregas `{ "profile": "claude-work", "name": "Trabajo" }` a `accounts` y corres `./install.sh` para que instale el mod en ese perfil.

## Token de respaldo

El login de Claude Code dura unas horas y la CLI lo renueva cuando la usas. Si una cuenta pasa días sin usarse, el login vence y la app no puede actualizarla. La tarjeta muestra "login vencido".

Para que siga funcionando, crea un token de larga duración y guárdalo en el Keychain:

```bash
CLAUDE_CONFIG_DIR=~/.claude-work claude setup-token
security add-generic-password -U -a "$USER" -s claude-usage-claude-work -w
```

El segundo comando te pide el token que imprimió el primero. El nombre del servicio es `claude-usage-<profile>`. Para `~/.claude` se omite `CLAUDE_CONFIG_DIR` y el servicio es `claude-usage-claude`.

Este token solo se usa en el respaldo, el del mensaje a Haiku. El endpoint de uso no lo acepta.

## Cómo obtiene los datos

Cada 15 minutos, o cuando aprietas actualizar, la app corre `claude-usage-refresh.sh`:

1. Si el perfil tiene un login vigente de Claude Code en el Keychain, lee `api.anthropic.com/api/oauth/usage`. No manda mensajes ni gasta cuota.
2. Si no, manda `claude -p "Responde solo: ok" --model haiku`. El mod `usage-alerts` lee los límites que trae la respuesta y los guarda en `~/Library/Caches/agent-kit/rate-limits-<perfil>.json`.

El mod hace lo mismo en cada sesión normal de Claude Code. Además manda una notificación de macOS cuando el uso de 5h cruza 50, 80 y 95%, y cuando el de 7d cruza 80 y 95%. Con `brew install terminal-notifier` las notificaciones salen con el ícono de Claude.

Tus credenciales solo se leen en tu Mac y solo van a la API de Anthropic.

## Firma

Queda firmada con tu equipo y sin perfil de aprovisionamiento, así que no vence a los 7 días. Lo que vence es el certificado de desarrollo, al año. Cuando pase, corre `./install.sh` de nuevo.

## Desinstalar

```bash
launchctl bootout gui/$(id -u)/local.claude-usage-bar
rm -rf ~/Applications/ClaudeUsage.app ~/Library/LaunchAgents/local.claude-usage-bar.plist ~/.config/claude-usage
claude plugin uninstall usage-alerts@claude-usage-widget
```

El último comando se corre una vez por perfil, con `CLAUDE_CONFIG_DIR=~/.<perfil>` delante en los que no son `~/.claude`.
