# Privacy Policy (DRAFT - needs owner and lawyer sign-off)

Engineering draft. Not legal advice. Do not publish without review.

Generic privacy baseline (data minimization, no production data in dev/test, secret handling): `~/.config/opencode/AGENTS.md` (Security and privacy). Project-specific rules below.

## English

What stays on device only: calendar events, tasks, notes, countdowns, tags. They leave only via Google sync, directly app to Google. Server never receives them.

What server stores (email account only): email + password hash + habits, habit logs, focus sessions. Nothing else. Used only for sync.

Tokens: sign-in tokens in device secure storage (keystore); never in OS backups without exclusion rules (see SECURITY_REVIEW.md).

Linux desktop: storage depends on how the app runs:
- Native Linux: when a Secret Service owns `org.freedesktop.secrets` and a guarded keyring round-trip succeeds, tokens persist in that keyring via `flutter_secure_storage`.
- Snap/Flatpak: libsecret 0.21 uses the Secret Portal file backend. The per-app master secret comes from the portal and the encrypted file lives in the app's sandbox data directory (Flatpak: under `~/.var/app/com.spotnik.ephemeron`; snap: under the snap user data). This is not the host keyring.
- Otherwise (headless, no bus, locked keyring, or any failure/timeout): memory-only tokens.

In all Linux cases, account identifiers (Google/Microsoft account email lists and the Microsoft active-account marker) are always mirrored to `SharedPreferences`, in both keyring and memory modes, so the account list survives restarts and a backend change. Access/refresh tokens, expiry timestamps and user ids are never in `SharedPreferences` and may require re-authentication after a restart.
Retention and deletion: sign-out removes that account's tokens and entry. Clearing app data, or uninstalling with data deletion (Flatpak `--delete-data`, snap remove --purge), removes the portal-encrypted file and `SharedPreferences`. No token or secret is written outside the native keyring or the portal-owned encrypted file.

No tracking: no analytics, advertising, or crash-reporting SDKs. No location, Bluetooth, or sensor data.

Rights (LGPD): export data (Settings > Backup); request deletion (Settings > Account > Delete remote data removes habits/focus from server). Add DPO contact before release.

Retention: local data until deleted. Server habit/focus data deleted on account deletion.

## Portugues (resumo)

O que fica so no dispositivo: eventos, tarefas, notas, contagens, etiquetas. Saem apenas na sincronizacao com Google, direto do app para servidores do Google. Nosso servidor nunca os recebe.

O que o servidor guarda (so com conta de e-mail): e-mail, hash da senha, habitos, registros de habitos, sessoes de foco. Nada mais.

Sem rastreamento: sem analytics, anuncios ou coleta de localizacao.

Linux: armazenamento depende de como o app roda:
- Linux nativo: quando um Secret Service possui `org.freedesktop.secrets` e uma verificacao guardada no keyring tem sucesso, os tokens persistem nesse keyring.
- Snap/Flatpak: o libsecret 0.21 usa o backend de arquivo do Secret Portal. O segredo mestre por app vem do portal e o arquivo criptografado fica no diretorio de dados do sandbox (Flatpak: em `~/.var/app/com.spotnik.ephemeron`; snap: nos dados do usuario do snap). Nao e o keyring do host.
- Caso contrario (headless, sem bus, keyring bloqueado ou falha/timeout): tokens apenas em memoria.

Em todos os casos no Linux, identificadores de conta (listas de e-mails das contas Google/Microsoft e o marcador de conta ativa da Microsoft) sao sempre espelhados no `SharedPreferences`, nos modos keyring e memoria, para a lista de contas sobreviver a reinicios e mudancas de backend. Tokens de acesso/refresh, prazos de expiracao e ids de usuario nunca ficam no `SharedPreferences` e podem exigir nova autenticacao apos reiniciar.

Retencao e exclusao: sair da conta remove os tokens e a entrada dessa conta. Limpar os dados do app, ou desinstalar com exclusao de dados (Flatpak `--delete-data`, snap remove --purge), remove o arquivo criptografado do portal e o `SharedPreferences`. Sem analytics, publicidade ou SDKs de crash. Nenhum token ou segredo e gravado fora do keyring nativo ou do arquivo criptografado controlado pelo portal.
Direitos (LGPD): exporte dados (Ajustes > Backup) e peca exclusao (Conta > Excluir dados remotos). Adicionar contato do controlador/DPO antes do lancamento.
