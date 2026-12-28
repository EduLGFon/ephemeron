# Privacy Policy (DRAFT - needs owner and lawyer sign-off)

Engineering draft. Not legal advice. Do not publish without review.

Generic privacy baseline (data minimization, no production data in dev/test, secret handling): see root `AGENTS.md` (Security and privacy). Project-specific rules below.

## English

What stays on device by default: calendar events, tasks, notes, countdowns, tags. They leave the device only when you enable a provider sync, directly app to that provider. There is no Ephemeron server; nothing is sent to one.

Google sync (optional): calendar events and tasks sync directly between the app and Google Calendar/Tasks.

Microsoft sync (optional): calendar events and To Do lists/tasks can sync two-way directly between the app and Microsoft Graph when you connect a Microsoft account. Shared primary calendars are imported manually.

OneNote notes sync (enabled by default; requires a signed-in Microsoft account with the `Notes.ReadWrite` scope): Ephemeron sends note titles, note bodies, and folder/section names to Microsoft Graph to sync notes with OneNote. You can turn it off from Notes.

Contacts import (optional, read-only): after you sign in and grant the needed scope, Ephemeron can import contacts from Google People (`contacts.readonly`) or Microsoft Contacts (`Contacts.Read`) for attendee picking. Imported fields stored locally: name, email address, phone numbers, photo URL, company, account, provider, remote id, and update time. Contacts stay on device and are never sent anywhere else. Contact data is not written to app logs. A contact removed from the provider is soft-deleted locally when it is no longer present in the provider import. No contact import runs without your provider sign-in and consent for that scope.

Habits and focus sync (no custom server): habits, habit logs and focus sessions sync through the cloud backup snapshots described below, directly app-to-provider. Snapshots are plaintext JSON protected by TLS in transit and the provider's Drive/OneDrive storage protection at rest; Ephemeron does not add client-side end-to-end encryption to the payload. They are never sent anywhere else.

Tokens: OAuth sign-in tokens are stored only in device secure storage via SafeSecureStorage (flutter_secure_storage; keystore/keyring/portal-backed secure storage where available); never in app logs, and never in OS backups without exclusion rules (see SECURITY_REVIEW.md).

Cloud backup (optional, auto-on-connect): after you connect a Google or Microsoft account, Ephemeron uploads the app backup payload (the same logical data exported by backup: local app tables such as calendar/task/note/habit/focus/countdown data as present in backup) and attachment bytes needed for restore. Backups are named `ephemeron-backup*` (provider-visible object name). Attachment names are sanitized before upload. Backup runs manually and also automatically at app start (throttled) once cloud backup is enabled. Uploads are controlled by the `Back up to cloud` switch in Settings (Account & sync), which starts on when an account is connected and can be turned off at any time; once off, uploads stop immediately while local backups continue. Settings also offers a `Validate cloud backup` check (switch, account, token) that uploads nothing. Cloud backup data goes directly app-to-provider (Google Drive appData / OneDrive AppRoot). No telemetry, analytics, advertising, or crash-reporting SDKs are included.

Linux desktop: storage depends on how the app runs:
- Native Linux: when a Secret Service owns `org.freedesktop.secrets` and a guarded keyring round-trip succeeds, tokens persist in that keyring via `flutter_secure_storage`.
- Snap/Flatpak: libsecret 0.21 uses the Secret Portal file backend. The per-app master secret comes from the portal and the encrypted file lives in the app's sandbox data directory (Flatpak: under `~/.var/app/com.spotnik.ephemeron`; snap: under the snap user data). This is not the host keyring.
- Otherwise (headless, no bus, locked keyring, or any failure/timeout): memory-only tokens.

In all Linux cases, account identifiers (Google/Microsoft account email lists and the Microsoft active-account marker) are always mirrored to `SharedPreferences`, in both keyring and memory modes, so the account list survives restarts and a backend change. Access/refresh tokens, expiry timestamps and user ids are never in `SharedPreferences` and may require re-authentication after a restart.
Retention and deletion: sign-out removes that account's tokens and entry. Clearing app data, or uninstalling with data deletion (Flatpak `--delete-data`, snap remove --purge), removes the portal-encrypted file and `SharedPreferences`. No token or secret is written outside the native keyring or the portal-owned encrypted file.

No tracking: no analytics, advertising, or crash-reporting SDKs. No location, Bluetooth, or sensor data.

Rights (LGPD): export data (Settings > Backup); request deletion (sign-out removes that account's tokens and entry; provider-held cloud backups are deleted from the provider). Add DPO contact before release.

Retention: local data until deleted. There is no Ephemeron server copy; habits/focus travel only in provider-held cloud backup snapshots.

## Portugues (resumo)

O que fica no dispositivo por padrao: eventos, tarefas, notas, contagens, etiquetas. Saem do dispositivo apenas quando voce ativa uma sincronizacao com provedor, diretamente do app para esse provedor. Nao existe servidor do Ephemeron; nada e enviado a um.

Sincronizacao Google (opcional): eventos e tarefas sincronizam diretamente entre o app e Google Calendar/Tasks. Os dados ficam apenas entre o app e o Google.

Sincronizacao Microsoft (opcional): eventos de calendario e listas/tarefas do To Do podem sincronizar nos dois sentidos diretamente entre o app e Microsoft Graph quando voce conecta uma conta Microsoft. Calendarios primarios compartilhados sao importados manualmente.

Sincronizacao de notas OneNote (ativada por padrao; exige uma conta Microsoft conectada com o escopo `Notes.ReadWrite`): o Ephemeron envia titulos de notas, corpos de notas e nomes de pastas/secoes ao Microsoft Graph para sincronizar notas com OneNote. Voce pode desativar em Notas.

Importacao de contatos (opcional, somente leitura): apos voce entrar e conceder o escopo necessario, o Ephemeron pode importar contatos do Google People (`contacts.readonly`) ou de Contatos Microsoft (`Contacts.Read`) para escolher participantes. Campos importados armazenados localmente: nome, e-mail, telefones, URL da foto, empresa, conta, provedor, id remoto e data de atualizacao. Os contatos ficam no dispositivo e nunca sao enviados a outro lugar. Dados de contato nao sao gravados em logs do app. Um contato removido no provedor e marcado como excluido localmente quando deixa de aparecer na importacao do provedor. Nenhuma importacao de contatos ocorre sem seu login/consentimento no provedor para esse escopo.

Sincronizacao de habitos e foco (sem servidor proprio): habitos, registros de habitos e sessoes de foco sincronizam pelos snapshots de backup em nuvem descritos abaixo, direto do app para o provedor. Os snapshots sao JSON em texto claro protegido por TLS em transito e pela protecao de armazenamento do Google Drive/OneDrive em repouso; o Ephemeron nao adiciona criptografia ponta a ponta no payload. Nunca sao enviados a outro lugar.

Tokens: tokens OAuth ficam apenas no armazenamento seguro do dispositivo via SafeSecureStorage (flutter_secure_storage; keystore/keyring/portal quando disponivel); nunca em logs do app e nunca em backups do SO sem regras de exclusao (veja SECURITY_REVIEW.md).

Backup em nuvem (opcional, ativado ao conectar): apos voce conectar uma conta Google ou Microsoft, o Ephemeron envia o payload de backup do app (os mesmos dados logicos do backup/exportacao local) e bytes de anexos necessarios para restauracao. Os backups usam nome `ephemeron-backup*`. Nomes de anexos sao sanitizados antes do upload. O backup roda manualmente e tambem automaticamente ao iniciar o app (com limitacao de frequencia) quando ativado. Os uploads sao controlados pelo botao `Backup na nuvem` em Configuracoes (Conta e sincronizacao), que ja inicia ativo quando uma conta esta conectada e pode ser desativado a qualquer momento; ao desativar, os uploads param na hora e os backups locais continuam. Configuracoes tambem oferece `Validar backup na nuvem` (botao, conta, token) que nao envia nada. Os dados vao direto do app para o provedor (Google Drive appData / OneDrive AppRoot). Sem telemetria, analytics, anuncios ou SDKs de crash.

Sem rastreamento: sem analytics, anuncios ou coleta de localizacao.

Linux: armazenamento depende de como o app roda:
- Linux nativo: quando um Secret Service possui `org.freedesktop.secrets` e uma verificacao guardada no keyring tem sucesso, os tokens persistem nesse keyring.
- Snap/Flatpak: o libsecret 0.21 usa o backend de arquivo do Secret Portal. O segredo mestre por app vem do portal e o arquivo criptografado fica no diretorio de dados do sandbox (Flatpak: em `~/.var/app/com.spotnik.ephemeron`; snap: nos dados do usuario do snap). Nao e o keyring do host.
- Caso contrario (headless, sem bus, keyring bloqueado ou falha/timeout): tokens apenas em memoria.

Em todos os casos no Linux, identificadores de conta (listas de e-mails das contas Google/Microsoft e o marcador de conta ativa da Microsoft) sao sempre espelhados no `SharedPreferences`, nos modos keyring e memoria, para a lista de contas sobreviver a reinicios e mudancas de backend. Tokens de acesso/refresh, prazos de expiracao e ids de usuario nunca ficam no `SharedPreferences` e podem exigir nova autenticacao apos reiniciar.

Retencao e exclusao: sair da conta remove os tokens e a entrada dessa conta. Limpar os dados do app, ou desinstalar com exclusao de dados (Flatpak `--delete-data`, snap remove --purge), remove o arquivo criptografado do portal e o `SharedPreferences`. Sem analytics, publicidade ou SDKs de crash. Nenhum token ou segredo e gravado fora do keyring nativo ou do arquivo criptografado controlado pelo portal.
Direitos (LGPD): exporte dados (Ajustes > Backup); peca exclusao (sair da conta remove os tokens e a entrada dessa conta; backups na nuvem do provedor sao excluidos no provedor). Adicionar contato do controlador/DPO antes do lancamento.
