<!--
SMBstack documentation
FILE: README.md
-->
# [SMBstack](https://github.com/maravento) — Samba Server Stack

[![status-maintained](https://img.shields.io/badge/status-maintained-purple.svg)](https://github.com/maravento/smbstack)
[![last commit](https://img.shields.io/github/last-commit/maravento/smbstack)](https://github.com/maravento/smbstack)
[![Stargazers](https://img.shields.io/github/stars/maravento/smbstack?label=Stargazers)](https://github.com/maravento/smbstack/stargazers)
[![Twitter Follow](https://img.shields.io/twitter/follow/maraventostudio.svg)](https://twitter.com/maraventostudio)

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <p>Many small and medium-sized businesses need to share files on their local network. They may also need to recover deleted files, review access records, manage files through a browser and control storage usage. Dedicated NAS devices often provide these functions, but their cost can be a barrier in some environments.</p>
      <p>One alternative is to use <strong>Samba</strong> on Linux. A standard installation lets you share files and folders; additional components are needed for the other functions.</p>
      <p><strong>SMBstack</strong> provides part of this infrastructure using <strong>Samba</strong> as its base for file sharing and permission management. It adds a recycle bin with separate channels according to the origin of the files, audit logs, a web panel for viewing and managing files and a daily disk usage report. It also incorporates mechanisms to monitor services, control folder sizes and back up the configuration.</p>
    </td>
    <td style="width: 50%; vertical-align: top;">
      <p>Muchas pequeñas y medianas empresas necesitan compartir archivos en su red local. Además, pueden necesitar recuperar archivos eliminados, consultar los accesos, gestionar archivos desde un navegador y controlar el espacio utilizado. Estas funciones suelen ofrecerse en dispositivos NAS, cuyo costo puede ser una barrera en algunos entornos.</p>
      <p>Una alternativa es usar <strong>Samba</strong> en Linux. La instalación estándar permite compartir archivos y carpetas; para añadir las demás funciones se necesitan componentes adicionales.</p>
      <p><strong>SMBstack</strong> proporciona parte de esta infraestructura utilizando <strong>Samba</strong> como base para compartir archivos y gestionar permisos. Añade una papelera de reciclaje con canales separados según el origen de los archivos, registros de auditoría, un panel web para consultar y gestionar archivos y un informe diario de uso de disco. También incorpora mecanismos para supervisar los servicios, controlar el tamaño de las carpetas y respaldar la configuración.</p>
    </td>
  </tr>
</table>

<!-- markdownlint-disable MD033 -->

## REQUIREMENTS

---

### Compatibility

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <p>Only tested on Ubuntu 24.04/26.04 LTS. Other versions or distributions are not tested and are used at your own risk.</p>
    </td>
    <td style="width: 50%; vertical-align: top;">
      <p>Solo probado en Ubuntu 24.04/26.04 LTS. Otras versiones o distribuciones no están probadas y se usan bajo tu responsabilidad.</p>
    </td>
  </tr>
</table>

### Network

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <p>Installation and update require the following:</p>
      <ul>
        <li>At least one interface must have an UP link and configured global IPv4.</li>
        <li>Internet access is required when installing or updating packages and downloading components.</li>
        <li>The selected LAN IPv4 must be static and persistent.</li>
      </ul>
      <p>The operation continues if the applicable requirements above are met; otherwise, it aborts.</p>
    </td>
    <td style="width: 50%; vertical-align: top;">
      <p>La instalación y actualización requieren lo siguiente:</p>
      <ul>
        <li>Al menos una interfaz debe tener enlace UP e IPv4 global configurada.</li>
        <li>Se requiere Internet para instalar o actualizar paquetes y descargar componentes.</li>
        <li>La IPv4 LAN seleccionada debe ser estática y persistente.</li>
      </ul>
      <p>La operación continúa si se cumplen los requisitos anteriores que correspondan; de lo contrario, aborta.</p>
    </td>
  </tr>
</table>

### Software

- Apache2 and PHP (`apache2`, `apache2-bin`, `apache2-data`, `apache2-doc`, `apache2-utils`, `libapache2-mod-php`, `php`); `smbsetup.sh --install` then reinstalls `apache2-doc`
- `rsyslog`, `logrotate`
- `acl`, `curl`, `openssl`, `cron`, `iproute2`, `sudo`, `systemd`, `util-linux`, `zip`, `unzip`, `python3`, `python3-yaml`, `passwd`, `libc-bin`, `diffutils` (checked by `smbsetup.sh`)
- `inotify-tools`, `procps`, `coreutils`, `findutils`, `systemd`, `util-linux`, `sed`, `grep` (checked by `tools/smbwatch.sh`)
- `coreutils`, `findutils`, `grep`, `systemd`, `util-linux` (checked by `serviceswatch.sh`)
- `zip`, `unzip`, `iproute2`, `coreutils`, `findutils`, `util-linux`, `cron`, `diffutils`, `grep` (checked by `tools/smbbk.sh`)
- `findutils`, `coreutils`, `util-linux`, `cron`, `php-cli`, `grep` (checked by `tools/smbreport.sh`)

```bash
apt-get install -y apache2 apache2-bin apache2-data apache2-doc apache2-utils \
    libapache2-mod-php php rsyslog logrotate \
    acl curl openssl cron iproute2 sudo systemd util-linux sed grep inotify-tools \
    procps coreutils findutils zip unzip php-cli python3 python3-yaml passwd libc-bin diffutils
apt-get install -y --reinstall apache2-doc
```

The Samba packages (`samba`, `samba-common`, `samba-common-bin`, `smbclient`, `winbind`, `cifs-utils`) are installed by `smbsetup.sh` itself.

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <strong>Important</strong>
      <ul>
        <li>Fresh installation aborts if SMBStack is already installed. Existing Samba packages and accounts are reused. Before installing packages, the installer lists existing Samba, Apache/PHP, rsyslog and rotation configurations it will modify and asks for confirmation. No cancels; Enter or Yes saves adjacent <code>.bak</code> copies and continues.</li>
        <li>An existing Samba account keeps its password unless the administrator chooses to change it. An existing shared folder is reported and its permissions are checked without replacing its contents. Uninstall asks which Samba accounts to remove; Enter removes none.</li>
        <li>The installer aborts if <code>nginx</code>, <code>lighttpd</code>, <code>caddy</code>, <code>ksmbd-tools</code> or <code>syslog-ng</code> are installed.</li>
        <li>The web panel listens on port <code>3092</code>, registered by <a href="https://www.iana.org/assignments/service-names-port-numbers/service-names-port-numbers.txt">IANA</a> as Unassigned.</li>
      </ul>
    </td>
    <td style="width: 50%; vertical-align: top;">
      <strong>Importante</strong>
      <ul>
        <li>La instalación nueva aborta si SMBStack ya está instalado. Reutiliza los paquetes y cuentas existentes de Samba. Antes de instalar paquetes, enumera las configuraciones existentes de Samba, Apache/PHP, rsyslog y rotación que modificará y pide confirmación. No cancela; Enter o Sí guarda copias <code>.bak</code> junto a los originales y continúa.</li>
        <li>Una cuenta Samba existente conserva su contraseña salvo que el administrador elija cambiarla. Si la compartida existe, informa y comprueba sus permisos sin reemplazar su contenido. La desinstalación pregunta qué cuentas de Samba borrar; Enter no borra ninguna.</li>
        <li>El instalador aborta si <code>nginx</code>, <code>lighttpd</code>, <code>caddy</code>, <code>ksmbd-tools</code> o <code>syslog-ng</code> están instalados.</li>
        <li>El panel web escucha en el puerto <code>3092</code>, registrado por <a href="https://www.iana.org/assignments/service-names-port-numbers/service-names-port-numbers.txt">IANA</a> como Sin asignar.</li>
      </ul>
    </td>
  </tr>
</table>

## REPOSITORY STRUCTURE

---

```
smbstack/
├── acl/                            # deployed to: /etc/smbstack/acl [0755 root:root]
│   └── commonveto.txt              # Samba veto list [0644 root:root]
│
├── conf/                           # Samba, rsyslog and Apache configuration
│   ├── fullaudit.conf              # deployed to: /etc/rsyslog.d/49-fullaudit.conf [0644 root:root]
│   ├── smb.conf                    # deployed to: /etc/samba/smb.conf [0644 root:root]
│   └── smbweb.conf                 # deployed to: /etc/apache2/sites-available/smbweb.conf [0644 root:root]
│
├── tools/                          # deployed to: /etc/smbstack/tools [0755 root:root]
│   ├── smbstackenv.sh              # shared Bash configuration reader [0644 root:root]
│   ├── smbbk.sh                    # Configuration backup and restore for smbstack [0750 root:root]
│   ├── smbreport.sh                # Disk usage report for the shared folder (daily cron) [0750 root:root]
│   ├── smbreport.php               # Builds the JSON of the disk usage report, called by smbreport.sh [0644 root:root]
│   └── smbwatch.sh                 # Shared folder size monitor (self-managed) [0750 root:root]
│
├── web/                            # deployed to: /var/www/smbstack/web [0755 www-data:www-data]
│   ├── i18n.js                     # Interface texts in English and Spanish [0644 www-data:www-data]
│   ├── icon.svg                    # PWA / apple-touch icon [0644 www-data:www-data]
│   ├── index.php                   # Main page (Shared / Audit / Report tabs) [0644 www-data:www-data]
│   ├── manifest.json               # PWA manifest [0644 www-data:www-data]
│   ├── smbshared.php               # Shared folder dynamic browser [0644 www-data:www-data]
│   ├── smbapi.php                  # Audit log and disk report reader API [0644 www-data:www-data]
│   ├── smbaudit-diagnostic.php     # Audit log diagnostic tool [0644 www-data:www-data]
│   ├── smbaudit.html               # Audit log viewer UI [0644 www-data:www-data]
│   ├── smbreport.html              # Disk report viewer UI [0644 www-data:www-data]
│   └── sw.js                       # PWA service worker (app-shell cache only) [0644 www-data:www-data]
│
└── smbsetup.sh                     # Installer: install, update, uninstall, status
```

### Additional Installed Paths

```
/var/www/smbstack/                  # panel root [0755 root:root]
├── .size_cache/                    # folder size cache [0700 www-data:www-data]
└── web/
    └── smbreport.json              # generated disk usage report [0640 root:www-data]

/etc/smbstack/                      # installed configuration root [0755 root:root]
└── smbstack.env                    # generated configuration [0640 root:www-data]

/etc/apache2/sites-enabled/
└── smbweb.conf                     # link to ../sites-available/smbweb.conf [0777 root:root]

/etc/cron.d/
├── serviceswatch                   # shared watchdog task [0644 root:root]
├── smbstack                        # scheduled tasks [0644 root:root]
└── smbstack.lock                   # cron writer lock [0600 root:root]

/etc/logrotate.d/
├── samba                           # Samba log rotation [0644 root:root]
├── serviceswatch                   # shared watchdog log rotation [0644 root:root]
├── smbstack                        # SMBstack log rotation [0644 root:root]
└── smbwatch                        # folder monitor log rotation [0644 root:root]

/etc/scr/
└── serviceswatch.sh                # shared services watchdog, downloaded from vault [0750 root:root]

/etc/systemd/system/
└── smbwatch.service                # folder monitor service, written by smbwatch.sh [0644 root:root]

/etc/bak/smbstack/                  # last three configuration backups [0700 root:root]

/var/log/
├── samba/                          # Samba log directory, observed [0750 root:adm]
│   ├── log.audit                   # Samba audit log [0660 root:adm]
│   └── log.samba                   # Samba log, initial permissions [0660 root:adm]
├── smbwatch.log                    # folder monitor log [0640 root:root]
├── serviceswatch.log               # shared watchdog log [0640 root:adm after rotation]
└── smbstack.log                    # backup and report log [0640 root:adm]

smbsetup.log                        # installer log, reset each run

/home/$local_user/shared/           # Shared folder (independent of the installer)
├── .recycle/                       # Recycle Bin (smbguest/, www-data/, smbwatch/)
└── DEMO/                           # Demo folder

```

## HOW TO USE

---

```bash
git clone --depth=1 https://github.com/maravento/smbstack.git
cd smbstack

# Install
sudo bash smbsetup.sh --install

# Update
sudo bash smbsetup.sh --update

# Uninstall
sudo bash smbsetup.sh --uninstall

# Status
sudo bash smbsetup.sh --status

# Interactive menu
sudo bash smbsetup.sh
```

## SCOPE

---

| SCOPE | ALCANCE |
|---|---|
| <ul> <li>Installs and configures Samba with a shared folder, recycle bin and group permissions.</li> <li>Configures audit logging through <code>rsyslog</code> to <code>/var/log/samba/log.audit</code>.</li> <li>Deploys a web panel with three tabs at <code>http://localhost:3092/</code>: shared folder, audit log and disk usage report.</li> <li>Configures <code>logrotate</code> for the Samba logs.</li> <li>Downloads and installs the shared <code>serviceswatch.sh</code> watchdog if it is missing. Cron runs it every minute.</li> <li>Includes <code>smbwatch.sh</code>, a shared folder size monitor managed separately from the installer.</li> <li>Provides a configuration backup tool (<code>smbbk.sh</code>), run through cron monthly.</li> <li>Installs a disk usage report (<code>smbreport.sh</code>), run through cron daily at 03:00.</li> <li>Saves the installation configuration to <code>/etc/smbstack/smbstack.env</code> for future updates.</li> <li>Keeps NetBIOS disabled by default. It can be enabled manually if required; see the NetBIOS section.</li> </ul> | <ul> <li>Instala y configura Samba con una carpeta compartida, papelera de reciclaje y permisos de grupo.</li> <li>Configura la auditoría mediante <code>rsyslog</code> en <code>/var/log/samba/log.audit</code>.</li> <li>Despliega un panel web con tres pestañas en <code>http://localhost:3092/</code>: carpeta compartida, registro de auditoría e informe de uso de disco.</li> <li>Configura <code>logrotate</code> para los registros de Samba.</li> <li>Descarga e instala el vigilante compartido <code>serviceswatch.sh</code> si no existe. Cron lo ejecuta cada minuto.</li> <li>Incluye <code>smbwatch.sh</code>, un monitor de espacio que se administra por separado y no depende del instalador.</li> <li>Proporciona una herramienta de respaldo de configuración (<code>smbbk.sh</code>), ejecutada mediante cron mensualmente.</li> <li>Instala un informe de uso de disco (<code>smbreport.sh</code>), ejecutado mediante cron diariamente a las 03:00.</li> <li>Guarda la configuración de la instalación en <code>/etc/smbstack/smbstack.env</code> para futuras actualizaciones.</li> <li>Mantiene NetBIOS deshabilitado por defecto. Puede activarse manualmente si es necesario; consulte la sección NetBIOS.</li> </ul> |
| **OUT OF SCOPE** | **FUERA DE ALCANCE** |
| <ul> <li>Active Directory / domain controller.</li> <li>Multiple shared folders.</li> <li>Custom paths outside <code>/home/$local_user/</code> (require manual editing).</li> <li>IPv6.</li> <li>LDAP.</li> </ul> | <ul> <li>Active Directory / controlador de dominio.</li> <li>Múltiples carpetas compartidas.</li> <li>Rutas personalizadas fuera de <code>/home/$local_user/</code> (requieren edición manual).</li> <li>IPv6.</li> <li>LDAP.</li> </ul> |

## HOW IT WORKS

---

### Update checks

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">Update applies the <code>SMB_PANEL_PORT</code> port to Apache and adds a missing <code>Listen</code>. If the port changed, it removes the previous <code>Listen</code> on <code>127.0.0.1</code>. It aborts if the new port is in use or invalid. It aligns the installed VirtualHost port and validates Apache before resuming services.</td>
    <td style="width: 50%; vertical-align: top;">La actualización aplica a Apache el puerto de <code>SMB_PANEL_PORT</code> y añade el <code>Listen</code> ausente. Si el puerto cambió, quita el <code>Listen</code> anterior en <code>127.0.0.1</code>. Aborta si el puerto nuevo está ocupado o es inválido. Ajusta el puerto del VirtualHost instalado y valida Apache antes de reanudar los servicios.</td>
  </tr>
</table>

| Step | Description | Descripción |
|---|---|---|
| Before copying | The installer checks all required source files and destinations, write access, available space, immutable attributes and relevant locks. | El instalador comprueba todos los orígenes y destinos, escritura, espacio disponible, atributos inmutables y bloqueos relevantes. |
| Backup | The installer invokes `smbbk.sh`. If `smbbk.sh` fails, the installer aborts before pausing consumers or replacing files, without writing `done`. | El instalador invoca `smbbk.sh`. Si `smbbk.sh` falla, el instalador aborta antes de pausar procesos o reemplazar archivos, sin escribir `done`. |
| Pause | The installer pauses its cron file and stops affected services and daemons. It verifies they have stopped and waits for running jobs before replacing files. If a pause fails before any replacement, the installer attempts to resume the previous consumers and schedule. | El instalador pausa su archivo cron y detiene los servicios y demonios afectados. Comprueba su detención y espera que terminen las tareas en ejecución antes de reemplazar archivos. Si falla una pausa antes de reemplazar archivos, el instalador intenta reanudar los procesos y la programación anteriores. |
| Copy | The installer repeats the checks immediately before copying. It verifies every replacement and its file contents. If a replacement fails, it aborts without `done`; it does not resume the consumers or restore the backup. The paused schedule remains at `/etc/cron.d/smbstack.update-disabled`. | El instalador repite las comprobaciones inmediatamente antes de copiar. Comprueba cada reemplazo y el contenido copiado. Si falla un reemplazo, aborta sin `done`; no reanuda los procesos ni restaura el respaldo. La programación pausada permanece en `/etc/cron.d/smbstack.update-disabled`. |
| Finish | The installer regenerates its complete cron file and resumes the consumers that were active. It writes `done` only after successful completion. | El instalador regenera su archivo cron completo y reanuda los procesos que estaban activos. Escribe `done` únicamente si termina correctamente. |

### Installer behavior

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      Only interfaces with an UP link and global IPv4 are candidates. With none, abort; with one, select LAN automatically; with several, ask for LAN and omit the others. A caller can provide <code>SMBSTACK_IFACE</code>; validate it against the candidates and reuse it without asking for the interface. With several LAN IPv4 addresses, ask which to use, including when the interface was supplied by a caller. Save the selected address in <code>SERVER_IP</code>. Derive the network and mask from the selected address and its actual prefix. When no caller provides the LAN, the installer asks whether to keep a static IPv4. If the answer is no, or the IPv4 is dynamic, it asks for a static IPv4 and mask and saves them in the system network configuration.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Solo son candidatas las interfaces con enlace UP e IPv4 global. Sin candidatas, aborta; con una, selecciona LAN automáticamente; con varias, pregunta LAN y omite las demás. Otro instalador puede proporcionar <code>SMBSTACK_IFACE</code>; se valida contra las candidatas y se reutiliza sin preguntar la interfaz. Con varias IPv4 en LAN, pregunta cuál utilizar, incluso si otro instalador proporcionó la interfaz. Guarda la dirección elegida en <code>SERVER_IP</code>. Calcula red y máscara desde la dirección seleccionada y su prefijo real. Si ningún instalador proporciona la LAN, pregunta si se conserva la IPv4 estática. Si la respuesta es no, o la IPv4 es dinámica, pide una IPv4 estática y su máscara y las guarda en la configuración de red del sistema.
    </td>
  </tr>
</table>

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      The installer will prompt for:
    </td>
    <td style="width: 50%; vertical-align: top;">
      El instalador preguntará por:
    </td>
  </tr>
</table>

| Prompt | Description | Descripción |
|--------|-------------|-------------|
| Shared folder name | Name for the shared folder (created under `/home/$local_user/`). Same ASCII format and 1–255 character limit described for `WATCH_ROOT_ALLOW` | Nombre de la carpeta compartida (creada bajo `/home/$local_user/`). Mismo formato ASCII y límite de 1 a 255 caracteres descritos para `WATCH_ROOT_ALLOW` |
| Network interface | Selected from available interfaces listed. The Samba network is derived from its address and prefix | Seleccionada de las interfaces disponibles listadas. La red de Samba se deriva de su dirección y prefijo |
| Samba password | Password for the automatically detected account | Contraseña de la cuenta detectada automáticamente |

> To use a shared folder located outside `/home/$local_user/`, edit `/etc/samba/smb.conf` and `/etc/apache2/sites-available/smbweb.conf` manually after the installation.
>
> Para utilizar una carpeta compartida ubicada fuera de `/home/$local_user/`, edita manualmente `/etc/samba/smb.conf` y `/etc/apache2/sites-available/smbweb.conf` después de la instalación.

#### Interface

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      Set <code>SMBSTACK_IFACE</code> to skip the interactive interface selection. For example:<br><br><code>sudo SMBSTACK_IFACE=eth1 bash smbsetup.sh --install</code><br><br>Another installer deploying SMBstack can use this variable to provide the interface it already knows.<br><br><code>$local_user</code> is the local Linux user that the installer detects automatically.<br><br>The installer looks for an account whose UID falls within the range in <code>/etc/login.defs</code>, whose login shell is enabled and that belongs to the <code>sudo</code> group. If several accounts match, it selects the one with the lowest UID.<br><br>That account owns the shared folder and provides the base name for the Samba username.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Define <code>SMBSTACK_IFACE</code> para omitir la selección interactiva de la interfaz. Por ejemplo:<br><br><code>sudo SMBSTACK_IFACE=eth1 bash smbsetup.sh --install</code><br><br>Otro instalador que despliega SMBstack puede utilizar esta variable para proporcionar la interfaz que ya conoce.<br><br><code>$local_user</code> es el usuario local de Linux que el instalador detecta automáticamente.<br><br>El instalador busca una cuenta con UID dentro del rango de <code>/etc/login.defs</code>, una shell habilitada y pertenencia al grupo <code>sudo</code>. Si encuentra varias, elige la de UID más bajo.<br><br>Usa esa cuenta como propietaria de la carpeta compartida y como base para el nombre de usuario de Samba.
    </td>
  </tr>
</table>

#### Updated and removed files

| File | `--update` | `--uninstall` |
|------|-----------|---------------|
| `conf/smb.conf` | ⛔ not touched (user-customized) | ⛔ preserved (contains user data); the veto list is copied into it; see the note below |
| `/etc/rsyslog.conf`, `/etc/logrotate.d/samba`, `/etc/logrotate.d/rsyslog` | ⛔ not touched | ⛔ preserved; see the note below |
| `/etc/default/samba` | ⛔ content preserved; adds `SMBDOPTIONS` and `WINBINDOPTIONS`, empty, if missing | ⛔ preserved |
| `/etc/logrotate.d/apache2` | ✅ overwritten | ⛔ preserved |
| `/etc/php/*/apache2/conf.d/99-project-php-hardening.ini` (sets `file_uploads = Off` for every Apache site; only the SMBStack panel enables uploads) | ⛔ not touched | ⛔ preserved |
| `conf/fullaudit.conf` | ⛔ content not touched (user-customized); renamed to `49-fullaudit.conf` if it has the previous name | ⛔ preserved; `smb.conf` keeps recording to `log.audit` |
| `conf/smbweb.conf` | Preserved; VirtualHost ports set to `SMB_PANEL_PORT` | ✅ removed |
| `acl/commonveto.txt` | ⛔ content not touched; owner and mode repaired | ✅ removed, after copying it into `smb.conf` |
| `web/i18n.js` | ✅ overwritten | ✅ removed |
| `web/index.php` | ✅ overwritten | ✅ removed |
| `web/smbaudit.html` | ✅ overwritten | ✅ removed |
| `web/smbapi.php` | ✅ overwritten | ✅ removed |
| `web/smbaudit-diagnostic.php` | ✅ overwritten | ✅ removed |
| `web/smbshared.php` | ✅ overwritten | ✅ removed |
| `web/smbreport.html` | ✅ overwritten | ✅ removed |
| `web/manifest.json` | ✅ overwritten | ✅ removed |
| `web/sw.js` | ✅ overwritten | ✅ removed |
| `web/icon.svg` | ✅ overwritten | ✅ removed |
| `tools/smbbk.sh` | ✅ overwritten | ✅ removed, with the project cron file |
| `tools/smbreport.sh` | ✅ overwritten | ✅ removed, with the project cron file |
| `tools/smbreport.php` | ✅ overwritten | ✅ removed |
| `tools/smbstackenv.sh` | ✅ overwritten | ✅ removed |
| `tools/smbwatch.sh` | ✅ overwritten | ✅ removed |
| `smbwatch.service` | ✅ rewritten if smbwatch is installed | ✅ removed |
| `/etc/scr/serviceswatch.sh` | ✅ overwritten | ✅ removed only if PyDHCP, Proxymon and UHM are not installed |
| `/etc/smbstack/smbstack.env` | ⛔ preserved; adds `SMB_PANEL_PORT` if missing | ✅ removed |
| Logs `/var/log/smbstack.log` and `/var/log/smbwatch.log` | ⛔ preserved | ✅ removed |
| `www-data` ACL on the user's home | ⛔ preserved | ✅ removed |
| Shared folder (`/home/$local_user/shared/`) | ⛔ never touched | ⛔ never touched |
| Samba accounts, except `smbguest` | ⛔ preserved | Asks which ones to remove; Enter removes none |
| `smbguest` system user, its Samba account and its ACL on the user's home | ⛔ preserved | ⛔ preserved: the preserved `smb.conf` still uses it; see the note below |
| APT packages (Samba, Apache, PHP and the rest of the installer list) | ✅ missing ones installed | ⛔ preserved |

#### Uninstall out of scope

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      Shows a warning with everything that will be deleted, asks to proceed and then requires typing <code>YES</code> in uppercase. Any other answer cancels the whole uninstall.<br><br><code>--uninstall</code> removes all of SMBStack, including <code>smbstack.env</code>. Samba and rsyslog stay, with <code>smb.conf</code>, <code>rsyslog.conf</code>, the audit rule <code>/etc/rsyslog.d/49-fullaudit.conf</code>, <code>logrotate.d/samba</code>, <code>logrotate.d/rsyslog</code> and <code>/etc/default/samba</code> as SMBStack left them. The veto list is copied into <code>smb.conf</code>, so the share keeps blocking the same extensions. If this fails, the uninstall stops before removing SMBStack. The shared folder and the <code>smbguest</code> user also stay. They hold user data.<br><br>It lists the Samba accounts of the server, except <code>smbguest</code>, and asks which ones to remove: numbers separated by commas, <code>all</code>, or Enter for none. Only the Samba account is removed; the Linux user and its files stay.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Muestra una advertencia con todo lo que se eliminará, pide confirmar y luego exige escribir <code>YES</code> en mayúsculas. Cualquier otra respuesta cancela toda la desinstalación.<br><br><code>--uninstall</code> elimina todo SMBStack, incluido <code>smbstack.env</code>. Samba y rsyslog quedan, con <code>smb.conf</code>, <code>rsyslog.conf</code>, la regla de auditoría <code>/etc/rsyslog.d/49-fullaudit.conf</code>, <code>logrotate.d/samba</code>, <code>logrotate.d/rsyslog</code> y <code>/etc/default/samba</code> tal como los dejó SMBStack. La lista de extensiones se copia dentro de <code>smb.conf</code>, así que la compartida sigue bloqueando las mismas. Si esto falla, la desinstalación se detiene antes de eliminar SMBStack. También quedan la carpeta compartida y el usuario <code>smbguest</code>. Contienen datos del usuario.<br><br>Muestra las cuentas de Samba del servidor, excepto <code>smbguest</code>, y pregunta cuáles borrar: números separados por comas, <code>all</code> para todas, o Enter para ninguna. Solo se borra la cuenta de Samba; el usuario de Linux y sus archivos se quedan.
    </td>
  </tr>
</table>

| Command | Description | Descripción |
|---|---|---|
| `sudo cp -f /etc/samba/smb.conf.bak /etc/samba/smb.conf`<br>`sudo cp -f /etc/logrotate.d/samba.bak /etc/logrotate.d/samba`<br>`sudo systemctl restart smbd` | Keep Samba with its original files | Conservar Samba con sus archivos originales |
| `sudo sed -i 's/\bsmbguest\b/NEW_USER/g' /etc/samba/smb.conf`<br>`sudo systemctl restart smbd` | Keep the current `smb.conf` and replace `smbguest` with another user | Conservar el `smb.conf` actual y reemplazar `smbguest` por otro usuario |
| `sudo pdbedit -x smbguest`<br>`sudo setfacl -x u:smbguest /home/LOCAL_USER`<br>`sudo userdel smbguest` | Remove `smbguest`. The current `smb.conf` uses `smbguest` for guest access to the share. Before removing it, either restore the original `smb.conf` or replace `smbguest` with another user in `smb.conf`, so that `smb.conf` no longer uses it. If you remove it first, guest access to the share stops working | Eliminar `smbguest`. El `smb.conf` actual usa `smbguest` para el acceso de invitados a la compartida. Antes de eliminarlo, restaura el `smb.conf` original o reemplaza `smbguest` por otro usuario en `smb.conf`, para que `smb.conf` ya no lo use. Si lo eliminas antes, el acceso de invitados a la compartida deja de funcionar |
| `sudo systemctl stop smbd nmbd winbind`<br>`sudo apt purge --auto-remove samba samba-common samba-common-bin smbclient winbind cifs-utils`<br>`sudo rm -rf /etc/samba /etc/default/samba /var/lib/samba /var/log/samba /var/cache/samba`<br>`sudo rm -f /etc/rsyslog.d/49-fullaudit.conf`<br>`sudo systemctl restart rsyslog` | Remove Samba completely, with every Samba configuration, account and log on the server | Eliminar Samba por completo, con toda su configuración, cuentas y logs del servidor |
| `sudo cp -f /etc/rsyslog.conf.bak /etc/rsyslog.conf`<br>`sudo cp -f /etc/logrotate.d/rsyslog.bak /etc/logrotate.d/rsyslog`<br>`sudo systemctl restart rsyslog` | Restore rsyslog. It is the system logger: restore it, do not remove it | Restaurar rsyslog. Es el registro del sistema: se restaura, no se elimina |
| `sudo rm -rf /home/LOCAL_USER/shared` | Remove the shared folder and its data | Eliminar la carpeta compartida y sus datos |

> A `.bak` exists only if the file existed before the installation. Replace `LOCAL_USER` with the owner of the shared folder and `NEW_USER` with the new user.
>
> Un `.bak` solo existe si el archivo existía antes de la instalación. Reemplaza `LOCAL_USER` por el dueño de la carpeta compartida y `NEW_USER` por el nuevo usuario.

#### Backup

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      Before updating, <code>--update</code> runs <code>tools/smbbk.sh</code> to back up the installation to <code>BACKUP_DIR</code>, which must be <code>/etc/bak/smbstack</code>. It replaces the web application and tools. It preserves the installed Samba and rsyslog configuration. For Apache, it preserves <code>smbweb.conf</code> while setting its VirtualHost ports to <code>SMB_PANEL_PORT</code>, and adds <code>Listen 127.0.0.1:&lt;port&gt;</code> to <code>ports.conf</code> if no listener for that port exists. It also regenerates project cron entries and log rotation rules. It repairs the owner and mode of <code>/etc/smbstack/acl</code> and <code>commonveto.txt</code>, without rewriting the list. It adds <code>SMB_PANEL_PORT=3092</code> to <code>smbstack.env</code> if the key is missing; the other lines stay the same.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Antes de actualizar, <code>--update</code> ejecuta <code>tools/smbbk.sh</code> para respaldar la instalación en <code>BACKUP_DIR</code>, que debe ser <code>/etc/bak/smbstack</code>. Reemplaza la aplicación web y las herramientas. Conserva la configuración instalada de Samba y rsyslog. Para Apache, conserva <code>smbweb.conf</code> y ajusta sus puertos de VirtualHost a <code>SMB_PANEL_PORT</code>; añade <code>Listen 127.0.0.1:&lt;puerto&gt;</code> a <code>ports.conf</code> si no existe una escucha para ese puerto. También regenera las entradas cron y las reglas de rotación de registros del proyecto. Repara el propietario y los permisos de <code>/etc/smbstack/acl</code> y <code>commonveto.txt</code>, sin reescribir la lista. Añade <code>SMB_PANEL_PORT=3092</code> a <code>smbstack.env</code> si falta la clave; las demás líneas no cambian.
    </td>
  </tr>
</table>

> Compare the installed configuration with the repository's <code>conf/</code> templates before applying template changes manually.
>
> Compare la configuración instalada con las plantillas de <code>conf/</code> del repositorio antes de aplicar manualmente cambios de esas plantillas.

### Status

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      Shows the status of the <code>smbd</code> and <code>winbind</code> services, the status of the <code>SMB_PANEL_PORT</code> port, the last five audit log entries and a <code>testparm</code> summary.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Muestra el estado de los servicios <code>smbd</code> y <code>winbind</code>, el estado del puerto <code>SMB_PANEL_PORT</code>, las últimas cinco entradas del registro de auditoría y un resumen de <code>testparm</code>.
    </td>
  </tr>
</table>

```bash
sudo bash smbsetup.sh --status
```

### smbstackenv.sh

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      Shared Bash reader installed at <code>/etc/smbstack/tools/smbstackenv.sh</code>. <code>smbsetup.sh</code>, <code>smbbk.sh</code>, <code>smbreport.sh</code> and <code>smbwatch.sh</code> load it with <code>source</code> and declare their allowed keys. It parses <code>smbstack.env</code> without executing it; file permissions and key validation remain with each caller. Installation and update deploy it before consumers; the backup and report tools also copy it when registering themselves. Do not run it separately or schedule it in cron.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Lector Bash compartido instalado en <code>/etc/smbstack/tools/smbstackenv.sh</code>. <code>smbsetup.sh</code>, <code>smbbk.sh</code>, <code>smbreport.sh</code> y <code>smbwatch.sh</code> lo cargan mediante <code>source</code> y declaran sus claves permitidas. Interpreta <code>smbstack.env</code> sin ejecutarlo; los permisos y la validación de claves permanecen en cada script. La instalación y la actualización despliegan el lector antes de sus consumidores; las herramientas de respaldo e informes también lo copian cuando se registran. No se ejecuta por separado ni se programa en cron.
    </td>
  </tr>
</table>

### Config

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      After installation, the main configuration files are:
    </td>
    <td style="width: 50%; vertical-align: top;">
      Tras la instalación, los archivos de configuración principales son:
    </td>
  </tr>
</table>

| Description | File |
|-------------|------|
| Samba main config | `/etc/samba/smb.conf` |
| Audit rsyslog rule | `/etc/rsyslog.d/49-fullaudit.conf` |
| Web vhost (audit + shared) | `/etc/apache2/sites-available/smbweb.conf` |
| Log rotation (Samba logs) | `/etc/logrotate.d/samba` |
| Log rotation (`smbwatch.sh`) | `/etc/logrotate.d/smbwatch` |
| Log rotation (Apache logs, `weekly`, `rotate 7`) | `/etc/logrotate.d/apache2` |
| Log rotation (system logs, `weekly`, `rotate 7`) | `/etc/logrotate.d/rsyslog` |
| Install config | `/etc/smbstack/smbstack.env` |

#### smbstack.env keys

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <code>smbsetup.sh</code> writes the keys listed below during <strong>install</strong> and never overwrites the file on <strong>update</strong>. <code>smbwatch.sh --install</code> adds four more of its own, <code>WATCH_LIMIT_GB</code>, <code>WATCH_EXCLUDE</code>, <code>WATCH_ROOT_ALLOW</code> and <code>WATCH_ROOT_SYSTEM</code>; see the smbwatch section.
    </td>
    <td style="width: 50%; vertical-align: top;">
      <code>smbsetup.sh</code> escribe las claves enumeradas abajo durante <strong>install</strong> y no sobrescribe el archivo en <strong>update</strong>. <code>smbwatch.sh --install</code> añade cuatro propias, <code>WATCH_LIMIT_GB</code>, <code>WATCH_EXCLUDE</code>, <code>WATCH_ROOT_ALLOW</code> y <code>WATCH_ROOT_SYSTEM</code>; ver la sección de smbwatch.
    </td>
  </tr>
</table>

| Variable | Read by | Description | Descripción |
|----------|---------|--------------|-------------|
| `LOCAL_USER` | `smbsetup.sh`, `smbbk.sh` | Non-root local user that owns the shared folder. The backups belong to `root`, so `smbbk.sh` only reads this account's `passwd` entry to record it | Usuario local sin privilegios que posee la carpeta compartida. Las copias pertenecen a `root`, así que `smbbk.sh` solo lee la entrada `passwd` de esta cuenta para registrarla |
| `SHARED_NAME` | `smbsetup.sh`, `smbshared.php` | Share name as the SMB clients see it | Nombre del recurso tal como lo ven los clientes SMB |
| `SHARED_PATH` | `smbsetup.sh`, `smbbk.sh`, `smbwatch.sh`, `smbreport.sh`, `smbshared.php` | Absolute path of the shared folder | Ruta absoluta de la carpeta compartida |
| `SMB_IFACE` | `smbsetup.sh`, `smbbk.sh` | Interface Samba binds to | Interfaz a la que se enlaza Samba |
| `SERVER_IP` | `smbsetup.sh`, `smbbk.sh`, `smbapi.php` | Server's own IPv4 on that interface. `smbapi.php` accepts it as an allowed CORS origin | IPv4 del servidor en esa interfaz. `smbapi.php` la acepta como origen CORS permitido |
| `SMB_PANEL_PORT` | `smbsetup.sh` | Web panel port, default `3092`, written without asking. To change it, edit this value and run `smbsetup.sh --update` | Puerto del panel web, por defecto `3092`, escrito sin preguntar. Para cambiarlo, edite este valor y ejecute `smbsetup.sh --update` |
| `SMBREPORT_TOP_ROWS`, `SMBREPORT_TOP_FILES` | `smbreport.sh` | Report ranking limits. Defaults: `30` rows and `50` files, written automatically without questions. Positive integers without leading zeros. Changing these defaults is not recommended. | Límites de los listados del informe. Valores iniciales: `30` filas y `50` archivos, escritos automáticamente sin preguntas. Enteros positivos sin ceros iniciales. No se recomienda modificarlos. |
| `MAX_LOG_LINES` | `smbapi.php`, `smbaudit-diagnostic.php` | Maximum audit records returned by `smbapi.php` per request; default `50000`. It reads the current log, then the previous one and up to six `.gz` rotations until the limit is reached. The CLI diagnostic uses the same value for the current log. The audit viewer's own request uses a fixed limit in its JavaScript, so raising this does not change what the UI asks for | Máximo de registros de auditoría devueltos por `smbapi.php` por petición; valor predeterminado `50000`. Lee el log vigente, después el anterior y hasta seis rotaciones `.gz` hasta alcanzar el límite. El diagnóstico CLI usa el mismo valor para el log vigente. La petición del visor usa un límite fijo en su JavaScript, así que subir esta clave no cambia lo que pide la interfaz |
| `TRUSTED_PROXIES` | `smbshared.php` | IPv4 addresses, comma-separated, whose `REMOTE_ADDR` is trusted to carry the real client IP in a header; default `127.0.0.1` | Direcciones IPv4 separadas por comas cuyo `REMOTE_ADDR` se considera fiable para traer la IP real del cliente en un encabezado; valor predeterminado `127.0.0.1` |

#### Trusted proxies

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <code>smbstack.env</code> sets <code>TRUSTED_PROXIES=127.0.0.1</code> by default.<br><br>This setting tells <code>web/smbshared.php</code> that, for requests arriving from <code>localhost</code>, it must use the <code>CF-Connecting-IP</code> or <code>X-Forwarded-For</code> header, when present, instead of <code>REMOTE_ADDR</code>. This way the loopback connection of a local tunnel is not recorded as the client address in the audit log.<br><br>The setting has no effect on direct access from the LAN.
    </td>
    <td style="width: 50%; vertical-align: top;">
      <code>smbstack.env</code> establece <code>TRUSTED_PROXIES=127.0.0.1</code> por defecto.<br><br>Esta configuración indica a <code>web/smbshared.php</code> que, para las solicitudes que llegan desde <code>localhost</code>, utilice el encabezado <code>CF-Connecting-IP</code> o <code>X-Forwarded-For</code>, cuando esté presente, en lugar de <code>REMOTE_ADDR</code>. De esta forma, la conexión loopback de un túnel local no se registra como la dirección del cliente en el registro de auditoría.<br><br>La configuración no tiene efecto sobre el acceso directo desde la LAN.
    </td>
  </tr>
</table>

#### Quick commands

```bash
# Verify Samba config | Verificar configuración de Samba
testparm

# Restart services | Reiniciar servicios
sudo systemctl restart smbd winbind

# View audit log | Ver log de auditoría
tail -f /var/log/samba/log.audit

# List Samba users | Listar usuarios de Samba
sudo pdbedit -L
```

### Recycle Bin

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      SMBstack uses the Samba <code>vfs_recycle</code> module to redirect deleted files to a hidden recycle bin, instead of removing them permanently. The bin is stored inside the shared folder, under <code>.recycle/</code>.
    </td>
    <td style="width: 50%; vertical-align: top;">
      SMBstack utiliza el módulo <code>vfs_recycle</code> de Samba para redirigir los archivos eliminados a una papelera de reciclaje oculta, en lugar de borrarlos permanentemente. Esta se almacena dentro de la carpeta compartida, en <code>.recycle/</code>.
    </td>
  </tr>
</table>

#### Recycle bin channels

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      SMBstack uses three independent channels to write to the recycle bin, each running under a different system context:
    </td>
    <td style="width: 50%; vertical-align: top;">
      SMBstack utiliza tres canales independientes para escribir en la papelera de reciclaje, cada uno ejecutándose bajo un contexto de sistema diferente:
    </td>
  </tr>
</table>

| Path | Written by | Purpose | Propósito |
|---|---|---|---|
| `.recycle/smbguest/` | SMB clients on the LAN, through `vfs_recycle` (`smbguest`, set by `force user` in `smb.conf`) | Holds files deleted by users from Windows or Linux over the network | Guarda los archivos borrados por los usuarios desde Windows o Linux por la red |
| `.recycle/www-data/` | The web interface running under Apache (`www-data`) | Holds files deleted from the browser panel | Guarda los archivos borrados desde el panel web |
| `.recycle/smbwatch/` | `tools/smbwatch.sh` (`root:root`) | Holds files moved out automatically when a monitored folder exceeds its size limit | Guarda los archivos retirados automáticamente cuando una carpeta monitoreada supera su límite de tamaño |

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      This is why the recycle bin directory contains one subdirectory per channel:
    </td>
    <td style="width: 50%; vertical-align: top;">
      Por eso el directorio de la papelera contiene un subdirectorio por canal:
    </td>
  </tr>
</table>

```
.recycle/
├── smbguest/               # Files deleted by Windows/Linux SMB clients on the LAN
│   └── DOCUMENTS/
│       ├── report.docx
│       └── Copy #1 of report.docx
├── www-data/               # Files deleted via the web browser interface
│   └── 20260623/
│       └── invoice.pdf
└── smbwatch/               # Files auto-moved by the size-limit watchdog
    └── 20260711/
        └── bigfile.iso
```

> the recycle bin lives inside the shared folder itself, so that recycling a file is a `mv` within the same filesystem: instantaneous and without copying data, something that would not happen if the bin were on another disk. For the details of each channel, see the *Web Interface*, *smbwatch* and *Configuration reference* sections.
>
> la papelera vive dentro de la propia carpeta compartida para que reciclar un archivo sea un `mv` dentro del mismo sistema de archivos: instantáneo y sin copiar datos, algo que no ocurriría si la papelera estuviera en otro disco. Para conocer el detalle de cada canal, consulta las secciones *Web Interface*, *smbwatch* y *Configuration reference*.

#### Recycle timestamp

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      The weekly cleanup deletes items based on their modification date. Each channel therefore updates that date when moving an item to the recycle bin. Otherwise, an old file could be deleted during the next cleanup even though it had only just been recycled.<br><br>Each channel updates the item's modification date with the current date when moving it to the bin:
    </td>
    <td style="width: 50%; vertical-align: top;">
      La limpieza semanal elimina elementos según su fecha de modificación. Por eso, al mover un archivo a la papelera, cada canal actualiza esa fecha. Si se conservara la fecha original, un archivo antiguo podría eliminarse en la siguiente limpieza aunque acabara de reciclarse.<br><br>Cada canal actualiza la fecha de modificación del elemento con la fecha actual al moverlo a la papelera:
    </td>
  </tr>
</table>

| Channel | Stamped by |
|---------|------------|
| SMB (LAN clients) | `recycle:touch_mtime = yes` in `smb.conf` |
| Web interface (Apache) | `web/smbshared.php`, applied recursively so a recycled folder carries its contents |
| Size-limit watchdog | `touch` after the move, in `tools/smbwatch.sh`; applied recursively to folders moved from the root |

> A restored item therefore carries the date it was recycled, not its original one.
>
> Por eso un elemento restaurado conserva la fecha en que fue reciclado, no la original.

#### File versioning

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      When <code>recycle:versions = yes</code> is active, deleting a file that already exists in the recycle bin does not overwrite it. The new copy is kept alongside the original with the <code>Copy #N of</code> prefix:
    </td>
    <td style="width: 50%; vertical-align: top;">
      Cuando <code>recycle:versions = yes</code> está activo, eliminar un archivo que ya existe en la papelera no lo sobrescribe. La nueva copia se conserva junto a la original con el prefijo <code>Copy #N of</code>:
    </td>
  </tr>
</table>

```
.recycle/smbguest/DOCUMENTS/
├── report.docx             ← first deletion
└── Copy #1 of report.docx  ← second deletion of the same file
```

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      To exclude specific file types from versioning, use <code>recycle:noversions</code>. These types are still recycled, but repeated deletions <strong>overwrite</strong> the previous copy in the bin rather than creating a numbered duplicate:
    </td>
    <td style="width: 50%; vertical-align: top;">
      Para excluir tipos de archivo del versionado, usa <code>recycle:noversions</code>. Estos archivos siguen yendo a la papelera, pero eliminaciones repetidas <strong>sobreescriben</strong> la copia anterior en lugar de crear una nueva numerada:
    </td>
  </tr>
</table>

```ini
# All files keep multiple versions:
recycle:versions = yes

# These types are recycled but NOT versioned — second delete overwrites the first:
recycle:noversions = *.dat,*.ini
```

> Use `noversions` for files where accumulating copies adds no value: runtime data files, config dumps, ini snapshots, and similar.
>
> Usa `noversions` para archivos donde acumular copias no aporta valor: archivos de datos en tiempo de ejecución, volcados de configuración, snapshots de ini y similares.

#### Configuration reference

| Parameter | Value | Purpose | Propósito |
|-----------|-------|---------|-----------|
| `recycle:repository` | `.recycle/%U` | SMB channel recycle bin, resolves to `smbguest` | Papelera del canal SMB, resuelve a `smbguest` |
| `recycle:directory_mode` | `0775` | Group-writable recycle directory | Directorio escribible por el grupo |
| `recycle:keeptree` | `yes` | Preserve original folder structure | Preservar estructura de carpetas |
| `recycle:versions` | `yes` | Keep multiple versions of deleted files | Mantener múltiples versiones |
| `recycle:noversions` | `*.dat,*.ini` | Exclude patterns from versioning | Excluir patrones del versionado |
| `recycle:touch` | `yes` | Update access time when recycled | Actualizar tiempo de acceso al reciclar |
| `recycle:touch_mtime` | `yes` | Update modification time when recycled; weekly cleanup uses this date | Actualiza la fecha de modificación al reciclar; la limpieza semanal utiliza esta fecha |
| `recycle:exclude` | `*.tmp,*.temp,*.o,…` | Permanently delete matching files | Eliminar permanentemente archivos que coincidan |
| `recycle:exclude_dir` | `/temp,/tmp,/cache,/.Trash-1000` | Bypass recycle bin for directories | Omitir papelera para directorios |
| `recycle:maxsize` | `1073741824` | Max file size (1 GB) | Tamaño máximo (1 GB) |
| `hide files` | `/.recycle/` | Hide recycle directory from clients | Ocultar papelera a los clientes |

#### Automatic cleanup

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      The installer registers a weekly cron job, run as <code>root</code>, that removes recycled files older than 7 days. For files deleted from the web panel, the date folder also counts: today's and those of the previous 7 days are kept:
    </td>
    <td style="width: 50%; vertical-align: top;">
      El instalador registra una tarea cron semanal, ejecutada como <code>root</code>, que elimina los archivos reciclados con más de 7 días de antigüedad. Para lo borrado desde el panel web también cuenta la carpeta con fecha: se conservan la de hoy y las de los 7 días anteriores:
    </td>
  </tr>
</table>

```bash
@weekly root LC_ALL=C find "/home/$local_user/shared/.recycle/" -depth -mindepth 2 -regextype posix-extended -mtime +6 ! -regex ".*/\.recycle/www-data/($(for day_count in {0..7}; do date -d "12:00 $day_count days ago" +\%Y\%m\%d; done | paste -sd "|"))(/.*)?" -delete >/dev/null 2>&1
```

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      To adjust the retention period, edit the project cron file. To inspect its entries, display the file:
    </td>
    <td style="width: 50%; vertical-align: top;">
      Para ajustar el período de retención, edita el archivo de tareas del proyecto. Para consultar sus entradas, muestra el archivo:
    </td>
  </tr>
</table>

```bash
# Edit project cron entries
sudo nano /etc/cron.d/smbstack

# Inspect project cron entries
sudo cat /etc/cron.d/smbstack
```

---

> The cleanup runs once a week and removes items that are seven days old or more, so an item remains in the bin for 7 to almost 14 days, depending on when it was moved there.
>
> Como la limpieza se ejecuta una vez por semana y elimina elementos con siete días o más, estos permanecen en la papelera entre 7 y casi 14 días, según cuándo se hayan movido allí.

### Full Audit

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      SMBstack uses the Samba <code>vfs_full_audit</code> module to record file operations in <code>/var/log/samba/log.audit</code> through <code>rsyslog</code>. Only successful operations are recorded; failures are excluded to keep the log clean.
    </td>
    <td style="width: 50%; vertical-align: top;">
      SMBstack utiliza el módulo <code>vfs_full_audit</code> de Samba para registrar las operaciones de archivos en <code>/var/log/samba/log.audit</code> mediante <code>rsyslog</code>. Solo se registran las operaciones exitosas; los fallos se excluyen para mantener el registro limpio.
    </td>
  </tr>
</table>

#### Configuration reference

| Parameter | Value | Description | Descripción |
|-----------|-------|-------------|-------------|
| `full_audit:logfile` | `/var/log/samba/log.audit` | Destination log file, written via the rsyslog rule in `/etc/rsyslog.d/49-fullaudit.conf`. | Archivo de log de destino, escrito mediante la regla rsyslog en `/etc/rsyslog.d/49-fullaudit.conf`. |
| `full_audit:prefix` | `%I\|%m\|%S` | Fields prepended to each log entry: `%I` = client IP address, `%m` = client machine name, `%S` = share name. | Campos que se anteponen a cada entrada del log: `%I` = IP del cliente, `%m` = nombre del equipo cliente, `%S` = nombre del share. |
| `full_audit:success` | `mkdirat renameat unlinkat pwrite` | VFS operations logged when they succeed. See table below. | Operaciones VFS que se registran cuando tienen éxito. Ver tabla a continuación. |
| `full_audit:failure` | `none` | No failed operations are logged. | No se registran operaciones fallidas. |
| `full_audit:facility` | `LOCAL5` | rsyslog facility used to route audit entries to the dedicated log file, keeping them separate from general system logs. | Facility de rsyslog usada para enrutar las entradas de auditoría al archivo dedicado, manteniéndolas separadas de los logs generales del sistema. |
| `full_audit:priority` | `notice` | Syslog priority level assigned to audit entries. | Nivel de prioridad syslog asignado a las entradas de auditoría. |

#### Logged operations

| Samba syscall | Triggered by | Desencadenado por |
|---------------|--------------|-------------------|
| `mkdirat` | Creating a directory via SMB or the web interface | Creación de un directorio vía SMB o la interfaz web |
| `renameat` | Renaming or moving a file or folder. Also triggered by Windows clients when saving a file (temp file + rename pattern). | Renombrado o movimiento de archivo o carpeta. También lo disparan los clientes Windows al guardar un archivo (patrón de archivo temporal + renombrado). |
| `unlinkat` | File deletion — permanent or moved to the recycle bin. See caveat below. | Borrado de archivo — permanente o movido a la papelera. Ver matiz abajo. |
| `pwrite` | Data written to an open file, via SMB or via the web interface. See caveat below. | Datos escritos en un archivo abierto, vía SMB o vía la interfaz web. Ver matiz abajo. |

##### Caveats

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <ul> <li><strong><code>renameat</code> format:</strong> recorded as <code>source_path|destination_path</code>. This operation does not appear for recycle bin operations.</li> <li><strong>Recycled vs. permanently deleted:</strong> <code>unlinkat</code> does not allow telling both operations apart, since <code>vfs_full_audit</code> intercepts the call before <code>vfs_recycle</code> redirects it. To determine what happened, check the <code>.recycle/</code> directory on the filesystem.</li> <li><strong><code>pwrite</code> source:</strong> it can be recorded both by Samba (SMB clients) and by <code>smbshared.php</code> (uploads from the web interface, which do not go through <code>smbd</code>). To tell them apart, check the syslog <code>$user</code> field before <code>smbd_audit:</code>; the web interface always records it as <code>www-data</code>.</li> <li><strong><code>aio write size = 0</code>:</strong> required so that large files are recorded. With another value, Samba writes large blocks through <code>pwrite_recv</code>, which is not audited. <code>--update</code> does not change <code>smb.conf</code>: on an existing server, edit the line and run <code>systemctl restart smbd</code>.</li> <li><strong>Copies made by the server:</strong> when a client asks Samba to copy a file inside the shared folder, the copy is not recorded.</li> <li><strong><code>/var/log/syslog</code>:</strong> audit entries go only to <code>log.audit</code>. If the server forwards <code>/var/log/syslog</code> to another server, they are not included.</li> </ul>
    </td>
    <td style="width: 50%; vertical-align: top;">
      <ul> <li><strong>Formato de <code>renameat</code>:</strong> se registra como <code>ruta_origen|ruta_destino</code>. Esta operación no aparece en las operaciones de la papelera de reciclaje.</li> <li><strong>Reciclado vs. eliminación permanente:</strong> <code>unlinkat</code> no permite distinguir entre ambas operaciones, ya que <code>vfs_full_audit</code> intercepta la llamada antes de que <code>vfs_recycle</code> la redirija. Para determinar qué ocurrió, comprueba el directorio <code>.recycle/</code> en el sistema de archivos.</li> <li><strong>Origen de <code>pwrite</code>:</strong> puede ser registrado tanto por Samba (clientes SMB) como por <code>smbshared.php</code> (subidas desde la interfaz web, que no pasan por <code>smbd</code>). Para distinguirlos, revisa el campo <code>$user</code> de syslog antes de <code>smbd_audit:</code>; la interfaz web siempre lo registra como <code>www-data</code>.</li> <li><strong><code>aio write size = 0</code>:</strong> necesario para que se registren los archivos grandes. Con otro valor, Samba escribe los bloques grandes mediante <code>pwrite_recv</code>, que no se audita. <code>--update</code> no cambia <code>smb.conf</code>: en un servidor ya instalado, edite la línea y ejecute <code>systemctl restart smbd</code>.</li> <li><strong>Copias hechas por el servidor:</strong> cuando un cliente pide a Samba copiar un archivo dentro de la carpeta compartida, la copia no se registra.</li> <li><strong><code>/var/log/syslog</code>:</strong> los registros de auditoría van solo a <code>log.audit</code>. Si el servidor reenvía <code>/var/log/syslog</code> a otro servidor, no se incluyen.</li> </ul>
    </td>
  </tr>
</table>

##### Why `openat` is not audited

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <code>openat</code> is not included in <code>full_audit:success</code> by default.<br><br>Every file or directory open generates an entry, including browsing, reads and downloads, not only writes. A single Explorer window open on a busy folder can produce dozens of near-identical lines per second.<br><br>This volume of records can hide the events actually worth reviewing, and adds no further traceability, since <code>pwrite</code> records the write itself.<br><br>To audit opens and reads as well, add it manually in <code>/etc/samba/smb.conf</code>:<br><br><code>full_audit:success = mkdirat renameat unlinkat pwrite openat</code><br><br>Then run <code>testparm</code> and <code>systemctl restart smbd</code>. <code>--update</code> will not modify this setting: <code>smb.conf</code> is not overwritten after the installation, so the change is preserved.
    </td>
    <td style="width: 50%; vertical-align: top;">
      <code>openat</code> no se incluye en <code>full_audit:success</code> por defecto.<br><br>Cada apertura de archivo o carpeta genera una entrada, incluida la navegación, las lecturas y las descargas, no solo las escrituras. Una sola ventana del Explorador abierta sobre una carpeta con actividad puede producir decenas de líneas casi idénticas por segundo.<br><br>Este volumen de registros puede ocultar los eventos que sí conviene revisar y no aporta trazabilidad adicional, ya que <code>pwrite</code> registra la escritura propiamente dicha.<br><br>Para auditar también las aperturas y lecturas, agréguelo manualmente en <code>/etc/samba/smb.conf</code>:<br><br><code>full_audit:success = mkdirat renameat unlinkat pwrite openat</code><br><br>Luego, ejecute <code>testparm</code> y <code>systemctl restart smbd</code>. <code>--update</code> no modificará este ajuste: <code>smb.conf</code> no se sobrescribe después de la instalación, por lo que el cambio se conserva.
    </td>
  </tr>
</table>

---

### serviceswatch

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <code>serviceswatch.sh</code> restarts stopped services. It is shared by PyDHCP, Proxymon, SMBStack and UHM, and a server has only one copy in <code>/etc/scr/</code>. Cron runs it every minute.<br><br>For SMBStack it checks <code>smbd</code>, <code>winbind</code>, <code>rsyslog</code> and <code>apache2</code>. It ignores services that are missing or disabled.<br><br>If a restart fails, it waits ten minutes before trying that service again. It does nothing while a project update is in progress.<br><br>The installer downloads it from <a href="https://raw.githubusercontent.com/maravento/vault/master/scripts/bash/serviceswatch.sh">vault</a> only if it is missing, and <code>--update</code> replaces it with the current version. If the download fails, the installer warns and continues; run <code>--update</code> later to get it. Uninstalling removes it only when none of the four projects remains.
    </td>
    <td style="width: 50%; vertical-align: top;">
      <code>serviceswatch.sh</code> levanta los servicios detenidos. Lo comparten PyDHCP, Proxymon, SMBStack y UHM, y un servidor tiene una sola copia en <code>/etc/scr/</code>. Cron lo ejecuta cada minuto.<br><br>Para SMBStack revisa <code>smbd</code>, <code>winbind</code>, <code>rsyslog</code> y <code>apache2</code>. Ignora los servicios que no existen o están deshabilitados.<br><br>Si un reinicio falla, espera diez minutos antes de volver a intentarlo con ese servicio. No hace nada mientras se actualiza un proyecto.<br><br>El instalador lo descarga de <a href="https://raw.githubusercontent.com/maravento/vault/master/scripts/bash/serviceswatch.sh">vault</a> solo si no existe, y <code>--update</code> lo reemplaza por la versión actual. Si la descarga falla, el instalador avisa y continúa; ejecute <code>--update</code> después para obtenerlo. La desinstalación lo quita solo cuando no queda ninguno de los cuatro proyectos.
    </td>
  </tr>
</table>

```bash
# sudo cat /etc/cron.d/serviceswatch
* * * * * root /etc/scr/serviceswatch.sh
```

```text
2026-12-16 11:08:01 WARNING: smbd is down -alert
2026-12-16 11:08:02 INFO: smbd restarted -fixed
```

> To stop a service for maintenance, disable it too: `sudo systemctl disable --now smbd`. Otherwise it starts again within a minute.
>
> Para detener un servicio por mantenimiento, deshabilítalo también: `sudo systemctl disable --now smbd`. De lo contrario, vuelve a arrancar en un minuto.

### smbwatch

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <code>smbwatch.sh</code> monitors first-level subfolders and their contents in real time with <code>inotifywait</code>.<br><br>If a folder exceeds its configured size limit, a newly completed or moved-in file is moved to <code>.recycle/smbwatch/&lt;YYYYMMDD&gt;/</code>. This channel is separate from <code>.recycle/smbguest/</code> and <code>.recycle/www-data/</code>. See <em>Recycle bin channels</em>.<br><br><code>smbwatch.sh</code> is managed independently of the installer, through five actions: <code>--install</code>, <code>--uninstall</code>, <code>--start</code>, <code>--stop</code> and <code>--status</code>.<br><br><code>--install</code> asks for the two values, creates and starts <code>smbwatch.service</code>. It requires an interactive terminal and is run once. <code>--uninstall</code> asks for confirmation before stopping the watcher, removing its service and deleting its four keys.<br><br><strong>Caution:</strong> Do not modify <code>smbstack.env</code> until SMBwatch removal finishes.<br><br><code>--start</code> and <code>--stop</code> start and stop <code>smbwatch.service</code>. At each start the watcher validates the keys. If a key is missing or invalid it aborts and names each failure in <code>/var/log/smbwatch.log</code>.<br><br>systemd starts the watcher on every boot and restarts it if it fails. The wait between attempts grows from 10 seconds to 5 minutes.<br><br>The folder list is built once, when the watcher starts. First-level folders can only be created by the administrator from the server shell, since SMB clients and the web panel are blocked at the share root. After creating one, run <code>--stop</code> and <code>--start</code> so the new folder is monitored.
    </td>
    <td style="width: 50%; vertical-align: top;">
      <code>smbwatch.sh</code> vigila en tiempo real las carpetas de primer nivel y su contenido mediante <code>inotifywait</code>.<br><br>Si una carpeta supera el límite configurado, mueve a <code>.recycle/smbwatch/&lt;AAAAMMDD&gt;/</code> los archivos que acaban de terminar de escribirse o que acaban de llegar. Este canal es independiente de <code>.recycle/smbguest/</code> y <code>.recycle/www-data/</code>. Consulta la sección <em>Recycle bin channels</em>.<br><br><code>smbwatch.sh</code> se administra de forma independiente del instalador, mediante cinco acciones: <code>--install</code>, <code>--uninstall</code>, <code>--start</code>, <code>--stop</code> y <code>--status</code>.<br><br><code>--install</code> solicita los dos valores, crea y arranca <code>smbwatch.service</code>. Requiere una terminal interactiva y se ejecuta una vez. <code>--uninstall</code> pide confirmación antes de detener el monitor, eliminar su servicio y borrar sus cuatro claves.<br><br><strong>Advertencia:</strong> No modifiques <code>smbstack.env</code> hasta que termine la desinstalación de SMBwatch.<br><br><code>--start</code> y <code>--stop</code> arrancan y detienen <code>smbwatch.service</code>. En cada arranque el vigilante valida las claves. Si falta una clave o es inválida, aborta y nombra cada fallo en <code>/var/log/smbwatch.log</code>.<br><br>systemd arranca el vigilante con el servidor y lo vuelve a levantar si falla. La espera entre intentos crece de 10 segundos a 5 minutos.<br><br>La lista de carpetas se construye una sola vez, al arrancar el vigilante. Las carpetas de primer nivel solo las crea el administrador desde la consola del servidor, porque los clientes SMB y el panel web no pueden escribir en la raíz del recurso. Después de crear una, ejecuta <code>--stop</code> y <code>--start</code> para que quede vigilada.
    </td>
  </tr>
</table>

| `smbstack.env` variable | Default | Purpose | Propósito |
|---|---|---|---|
| `WATCH_LIMIT_GB` | `10` | Size limit per monitored folder, in GB | Límite de tamaño por carpeta monitoreada, en GB |
| `WATCH_EXCLUDE` | `NONE` | Comma-separated folder names excluded from monitoring (e.g. `FINANCE,LEGAL`) | Nombres de carpetas separados por comas excluidas del monitoreo |
| `WATCH_ROOT_ALLOW` | `DEMO,DEMO2,demo.url` | Optional; `--install` writes `DEMO`, the folder created by `smbsetup.sh`, plus two samples of the format. Replace them with the real names. Comma-separated folders and files allowed in the share root (e.g. `FINANCE,LEGAL,SWIM.url`). Anything else that appears there is moved to the recycle bin. Names must be 1–255 ASCII characters: start with a letter or digit; then letters, digits, internal spaces, hyphens, underscores and dots. No trailing space or dot. Hidden names, non-ASCII characters, paths, wildcards and control characters are rejected. Separate names with commas, without surrounding spaces or empty entries. Matching is case-sensitive. An invalid list prevents startup; the warning identifies the entry number. Examples are not created automatically. Empty or missing: the root guard is off | Opcional; `--install` escribe `DEMO`, la carpeta que crea `smbsetup.sh`, y dos ejemplos del formato. Reemplázalos por los nombres reales. Carpetas y archivos separados por comas permitidos en la raíz del recurso (p. ej. `FINANCE,LEGAL,SWIM.url`). Todo lo demás que aparezca ahí se mueve a la papelera. Los nombres deben tener entre 1 y 255 caracteres ASCII: empezar por letra o número; después pueden contener letras, números, espacios internos, guiones, guiones bajos y puntos. No pueden terminar en espacio ni punto. Se rechazan nombres ocultos, caracteres no ASCII, rutas, comodines y caracteres de control. Separe los nombres con comas, sin espacios alrededor ni elementos vacíos. Se distinguen mayúsculas y minúsculas. Una lista inválida impide el arranque; el aviso identifica el número de elemento. Los ejemplos no se crean automáticamente. Vacía o ausente: la vigilancia de la raíz queda apagada |
| `WATCH_ROOT_SYSTEM` | `.Trash-*,System Volume Information,$RECYCLE.BIN,lost+found,.Trashes,.Spotlight-V100,.fseventsd,.TemporaryItems,LOST.DIR,.android_secure` | Required; `--install` writes it. Comma-separated system folders of Windows, Linux, macOS and Android in the share root. smbwatch never moves, measures or reports them. Names may be hidden; a trailing `*` matches any name that starts with the text before it (e.g. `.Trash-*`). Paths, commas and control characters are rejected. Missing or empty: `--start` aborts | Obligatoria; `--install` la escribe. Carpetas de sistema de Windows, Linux, macOS y Android en la raíz del recurso, separadas por comas. smbwatch nunca las mueve, mide ni informa. Se admiten nombres ocultos; un `*` final coincide con cualquier nombre que empiece por el texto anterior (p. ej. `.Trash-*`). Se rechazan rutas, comas y caracteres de control. Ausente o vacía: `--start` aborta |

#### Root guard

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      SMB clients cannot write in the share root, but the owner of the root and <code>root</code> can, for example a sync tool running on the server. With <code>WATCH_ROOT_ALLOW</code> set, the watcher moves any new folder or file of the root that is not in that list to <code>.recycle/smbwatch/&lt;YYYYMMDD&gt;/</code>. Entries already present at start are not moved; each one that is not in the list is reported with a <code>WARNING</code>. A listed name missing from the root, or an empty key, is reported too. <code>.recycle</code> is always allowed, and the names in <code>WATCH_ROOT_SYSTEM</code> are never moved or reported.<br><br>To add a new folder or file to the root: add its exact name to <code>WATCH_ROOT_ALLOW</code>, run <code>--stop</code> and <code>--start</code>, and then create it.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Los clientes SMB no pueden escribir en la raíz del recurso, pero el dueño de la raíz y <code>root</code> sí, por ejemplo una herramienta de sincronización que corre en el servidor. Con <code>WATCH_ROOT_ALLOW</code> definida, el vigilante mueve a <code>.recycle/smbwatch/&lt;AAAAMMDD&gt;/</code> cualquier carpeta o archivo nuevo de la raíz que no esté en esa lista. Lo que ya existe al arrancar no se mueve; cada entrada que no esté en la lista se informa con un <code>WARNING</code>. También se informa un nombre de la lista que no exista en la raíz, o la clave vacía. <code>.recycle</code> siempre está permitida, y los nombres de <code>WATCH_ROOT_SYSTEM</code> nunca se mueven ni se informan.<br><br>Para agregar una carpeta o archivo nuevo en la raíz: escribe su nombre exacto en <code>WATCH_ROOT_ALLOW</code>, ejecuta <code>--stop</code> y <code>--start</code>, y luego créalo.
    </td>
  </tr>
</table>

```text
2026-11-13 10:00:00 INFO: root guard on: 6 allowed name(s)
2026-11-13 10:00:00 WARNING: allowed but not in root: HACINEDA -alert
2026-11-13 10:00:00 WARNING: in root but not allowed: suelto.txt -alert
2026-11-13 10:05:12 INFO: moved from root to recycle: intruso.txt
```

```text
2026-11-13 10:00:00 WARNING: WATCH_ROOT_ALLOW not set, root guard off -alert
```

#### File Checks

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      The watcher checks a file when writing finishes or when the file arrives by a move or rename. This prevents a file moved from an excluded folder from bypassing the limit. Renaming a file inside a folder that is already over the limit also sends it to the recycle bin. Moving an entire folder is not monitored.
    </td>
    <td style="width: 50%; vertical-align: top;">
      smbwatch revisa los archivos cuando termina su escritura o cuando llegan por movimiento o renombrado; por eso, mover un archivo desde una carpeta excluida no evita el límite. Si renombras un archivo dentro de una carpeta que ya superó el límite, también se moverá a la papelera. El monitor no detecta el traslado de una carpeta completa.
    </td>
  </tr>
</table>

#### Commands

```bash
# Install (interactive: asks for the limit and the exclusions, writes the four
# WATCH keys, creates smbwatch.service and starts it). Run this
# once, from a terminal.
sudo /etc/smbstack/tools/smbwatch.sh --install

# Start
sudo /etc/smbstack/tools/smbwatch.sh --start

# Stop
sudo /etc/smbstack/tools/smbwatch.sh --stop

# Status (reports whether the watcher is running)
sudo /etc/smbstack/tools/smbwatch.sh --status

# Uninstall (asks for confirmation, stops it, removes the service and the four keys)
sudo /etc/smbstack/tools/smbwatch.sh --uninstall
```

#### Missing keys

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <code>--start</code> on a host where <code>--install</code> was never run asks to run it first and aborts. If the service exists but its keys are missing from <code>smbstack.env</code>, the watcher reports every missing key and then aborts. It collects all the failures first, so one pass is enough to fix them:
    </td>
    <td style="width: 50%; vertical-align: top;">
      <code>--start</code> en un host donde nunca se ejecutó <code>--install</code> pide ejecutarlo primero y aborta. Si el servicio existe pero faltan sus claves en <code>smbstack.env</code>, el vigilante informa cada clave que falta y luego aborta. Recoge todos los fallos primero, así una sola pasada basta para corregirlos:
    </td>
  </tr>
</table>

```text
2026-10-17 12:00:00 WARNING: WATCH_EXCLUDE missing line -alert
2026-10-17 12:00:00 WARNING: WATCH_ROOT_SYSTEM missing line -alert
2026-10-17 12:00:00 WARNING: WATCH_LIMIT_GB missing line -alert
2026-10-17 12:00:00 ERROR: [1/2] 3 key(s) invalid in smbstack.env
2026-10-17 12:00:00 ERROR: [2/2] run 'smbwatch.sh --install' first -abort
```

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <strong>After an update.</strong> <code>smbsetup.sh --update</code> replaces <code>smbwatch.sh</code> but does not add <code>smbwatch.sh</code> keys to <code>smbstack.env</code>. An installation made before <code>WATCH_ROOT_SYSTEM</code> existed lacks that key, so the watcher aborts at every start. Add the line to <code>/etc/smbstack/smbstack.env</code>, inside the SMBWATCH block, with the default value from the table above. Then run <code>smbwatch.sh --start</code>, or wait for systemd to start it. Running <code>smbwatch.sh --install</code> also adds the key, but asks again for the limit and the exclusions.
    </td>
    <td style="width: 50%; vertical-align: top;">
      <strong>Después de una actualización.</strong> <code>smbsetup.sh --update</code> reemplaza <code>smbwatch.sh</code> pero no añade claves de <code>smbwatch.sh</code> a <code>smbstack.env</code>. Una instalación hecha antes de que existiera <code>WATCH_ROOT_SYSTEM</code> no tiene esa clave, así que el vigilante aborta en cada arranque. Agrega la línea a <code>/etc/smbstack/smbstack.env</code>, dentro del bloque SMBWATCH, con el valor por defecto de la tabla anterior. Luego ejecuta <code>smbwatch.sh --start</code>, o espera a que systemd lo arranque. Ejecutar <code>smbwatch.sh --install</code> también añade la clave, pero vuelve a preguntar el límite y las exclusiones.
    </td>
  </tr>
</table>

```text
2026-10-17 12:00:00 INFO: smbwatch.service stopped
2026-10-17 12:00:00 INFO: SMBwatch status...
```

#### Monitored folder list

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      The list of monitored folders is built once, when <code>smbwatch</code> starts. First-level folders can only be created by the administrator from the server shell, since SMB clients and the web panel cannot create them at the root of the shared folder.<br><br>After adding a folder, restart <code>smbwatch</code> (<code>--stop</code> and then <code>--start</code>) so that it is included in the monitoring.
    </td>
    <td style="width: 50%; vertical-align: top;">
      La lista de carpetas monitoreadas se genera una sola vez al iniciar <code>smbwatch</code>. Las carpetas de primer nivel solo pueden ser creadas por el administrador desde el shell del servidor, ya que los clientes SMB y el panel web no pueden crearlas en la raíz de la carpeta compartida.<br><br>Después de agregar una carpeta, reinicia <code>smbwatch</code> (<code>--stop</code> y luego <code>--start</code>) para que quede incluida en el monitoreo.
    </td>
  </tr>
</table>

> `--install` enables the start on boot; `--uninstall` removes it. After `--stop`, the watcher stays stopped until `--start` or the next boot.
>
> `--install` activa el arranque con el servidor; `--uninstall` lo retira. Después de `--stop`, el monitor sigue detenido hasta `--start` o el próximo arranque.

### smbbk

| Description | Descripción |
|---|---|
| `smbbk.sh` creates a single compressed archive with SMBstack's configuration. It contains: <ul> <li>The project install tree.</li> <li>`smb.conf` and the audit ACL.</li> <li>Samba's private user database.</li> <li>The Apache VirtualHost and ports configuration.</li> <li>The `rsyslog` audit rule and the `logrotate` configurations.</li> <li>The `smbd.service` unit and the project cron file, `/etc/cron.d/smbstack`.</li> <li>A snapshot of the `smbguest` and `sambashare` users and groups.</li> </ul> It does not back up the shared folder's data, the logs or the ACLs of the shared folder itself. It only keeps the configuration needed to reproduce the stack. | `smbbk.sh` crea un único archivo comprimido con la configuración de SMBstack. Contiene: <ul> <li>El árbol de instalación del proyecto.</li> <li>`smb.conf` y la ACL de auditoría.</li> <li>La base de datos privada de usuarios de Samba.</li> <li>El VirtualHost y la configuración de puertos de Apache.</li> <li>La regla de auditoría de `rsyslog` y las configuraciones de `logrotate`.</li> <li>La unidad `smbd.service` y el archivo de tareas del proyecto, `/etc/cron.d/smbstack`.</li> <li>Una instantánea de los usuarios y grupos `smbguest` y `sambashare`.</li> </ul> No respalda los datos de la carpeta compartida, los registros ni las ACL de la propia carpeta compartida. Solo conserva la configuración necesaria para reproducir el stack. |
| `smbbk.sh` reads `BACKUP_DIR` from `smbstack.env` (Backup block). It must be `/etc/bak/smbstack`, a directory exclusive to `smbbk.sh`. Any other value aborts before anything is created, written or deleted. After publishing the archive, other contents are deleted and the three most recent archives are kept. | `smbbk.sh` lee `BACKUP_DIR` de `smbstack.env` (bloque Backup). Debe ser `/etc/bak/smbstack`, un directorio exclusivo de `smbbk.sh`. Cualquier otro valor aborta antes de crear, escribir o borrar nada. Tras publicar el respaldo, se elimina el resto del contenido y se conservan los tres respaldos más recientes. |
| Backs up SMBstack into `/etc/bak/smbstack/smbbk_<YYYYMMDD_HHMMSS>.zip`, keeping up to 3 archives. Paths that do not exist are skipped. Use `--restore` to restore one. | Respalda SMBstack en `/etc/bak/smbstack/smbbk_<YYYYMMDD_HHMMSS>.zip`, conservando hasta 3 comprimidos. Las rutas que no existan se omiten. Para restaurar uno, use `--restore`. |

| Command | Description | Descripción |
|---|---|---|
| `sudo bash smbbk.sh` | Create a backup now | Crear una copia ahora |
| `sudo bash smbbk.sh --install` | Register the `@monthly` cron entry | Registrar la entrada mensual en cron |
| `sudo bash smbbk.sh --uninstall` | Remove the cron entry, keeping the archives | Quitar la entrada de cron, conservando los comprimidos |
| `sudo bash smbbk.sh --restore` | Restore a backup chosen from the list | Restaurar una copia elegida de la lista |

#### Restore

| Description | Descripción |
|---|---|
| **Steps**. `--restore` lists the backups by date and asks you to choose one; Enter cancels. It shows what it replaces and asks you to type `RESTORE`. It then makes a new backup and stops if that fails. SMBstack must be installed. It works even if `smbstack.env` is missing or damaged. | **Pasos**. `--restore` lista las copias por fecha y pide elegir una; Enter cancela. Muestra lo que reemplaza y pide escribir `RESTORE`. Después crea una copia nueva y se detiene si falla. SMBstack debe estar instalado. Funciona aunque `smbstack.env` falte o esté dañado. |
| **Restored**. `/etc/smbstack`, `/var/www/smbstack`, `smb.conf`, `smbweb.conf`, the `rsyslog` audit rule, the project `logrotate` and cron files, and `smbwatch` with its folder list. Shared folders added to `smb.conf` after the backup are lost. | **Se restaura**. `/etc/smbstack`, `/var/www/smbstack`, `smb.conf`, `smbweb.conf`, la regla de auditoría de `rsyslog`, los archivos de `logrotate` y cron del proyecto, y `smbwatch` con su lista de carpetas. Se pierden las carpetas compartidas añadidas a `smb.conf` después de la copia. |
| **Not restored**. Samba accounts and passwords, `smbbk.sh`, `ports.conf`, `rsyslog.conf`, `smbd.service`, and the Samba and rsyslog log rotation. The current disk usage report is kept. Files that exist now and are not in the backup are kept. The panel keeps its current port, even if the backup has another one. | **No se restaura**. Las cuentas y contraseñas de Samba, `smbbk.sh`, `ports.conf`, `rsyslog.conf`, `smbd.service`, y la rotación de registros de Samba y rsyslog. Se conserva el informe de uso de disco actual. Los archivos que existen hoy y no están en la copia se conservan. El panel conserva su puerto actual, aunque la copia tenga otro. |
| **smbwatch**. If the backup includes it, it is enabled and started, even if it was uninstalled later. If the backup does not include it, an installed `smbwatch` stays stopped and a warning asks you to run its `--install`. | **smbwatch**. Si la copia lo incluye, se activa y se inicia, aunque se haya desinstalado después. Si la copia no lo incluye, el `smbwatch` instalado queda detenido y un aviso pide ejecutar su `--install`. |
| **Refused**. A damaged backup, one with unexpected files, one whose `smbstack.env` is invalid or has another `BACKUP_DIR`, one with an invalid `smb.conf`, or one whose user, shared folder or LAN IP does not exist on this server. | **Se rechaza**. Una copia dañada, una con archivos inesperados, una cuyo `smbstack.env` es inválido o tiene otro `BACKUP_DIR`, una con un `smb.conf` inválido, o una cuyo usuario, carpeta compartida o IP LAN no existe en este servidor. |
| **Interruption**. Samba restarts, so open files are disconnected for a few seconds. If the restore fails, the message says what to do: repeat it, or choose a known good backup. After a failed restore the chosen backup is kept, so there can be more than three until the next backup or restore that ends well. | **Interrupción**. Samba se reinicia, así que los archivos abiertos se desconectan unos segundos. Si la restauración falla, el mensaje indica qué hacer: repetirla o elegir una copia que haya funcionado. Tras una restauración fallida se conserva la copia elegida; puede haber más de tres hasta el siguiente respaldo o restauración que termine bien. |
| **After a failed update**. A failed `smbsetup.sh --update` leaves the project cron file paused. `--restore` activates it again and starts Apache. Choose a backup made before the failure: one made during the pause does not include the cron file. `--restore` does not run while `smbsetup.sh` is running. | **Después de una actualización fallida**. Un `smbsetup.sh --update` fallido deja en pausa el archivo cron del proyecto. `--restore` lo activa de nuevo e inicia Apache. Elija una copia anterior al fallo: una hecha durante la pausa no incluye el archivo cron. `--restore` no se ejecuta mientras `smbsetup.sh` esté en marcha. |

#### Backup types

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">This project uses two kinds of backup, with different purposes and rules.</td>
    <td style="width: 50%; vertical-align: top;">Este proyecto utiliza dos tipos de respaldo, con propósitos y reglas diferentes.</td>
  </tr>
</table>

| Type | Description | Descripción |
|---|---|---|
| Project backup | It is a copy of SMBstack's configuration intended for the administrator. It is stored in `/etc/bak/smbstack`, includes a timestamp in its name and up to three copies are kept.<br><br>Only `smbbk.sh` creates project backups. `smbsetup.sh --update` runs `smbbk.sh` before overwriting the application code, instead of keeping a copy of its own. | Es una copia de la configuración de SMBstack destinada al administrador. Se almacena en `/etc/bak/smbstack`, incluye una marca de tiempo en el nombre y se conservan hasta tres copias.<br><br>Solo `smbbk.sh` genera respaldos de proyecto. `smbsetup.sh --update` ejecuta `smbbk.sh` antes de sobrescribir el código de la aplicación, en lugar de mantener una copia propia. |
| Routine-operation backup | It is the copy a script takes of one specific file right before modifying it, to allow the change to be undone. It is stored next to the original file with the `.bak` suffix, and only one copy is kept. If the `.bak` already exists, it is not replaced, so it holds the file from before the first installation.<br><br>Some examples are `smb.conf.bak`, `rsyslog.conf.bak` and `ports.conf.bak`. | Es una copia que un script realiza de un archivo concreto justo antes de modificarlo, para permitir deshacer el cambio. Se almacena junto al archivo original con el sufijo `.bak` y solo se conserva una copia. Si el `.bak` ya existe, no se reemplaza, así que guarda el archivo anterior a la primera instalación.<br><br>Algunos ejemplos son `smb.conf.bak`, `rsyslog.conf.bak` y `ports.conf.bak`. |

### Project logs

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      Project log: <code>/var/log/smbstack.log</code>. Installation and update configure weekly rotation in <code>/etc/logrotate.d/smbstack</code>, keeping seven previous files plus the active log. Compression starts on the next rotation. Empty logs are not rotated; missing logs are tolerated.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Log del proyecto: <code>/var/log/smbstack.log</code>. La instalación y la actualización configuran rotación semanal en <code>/etc/logrotate.d/smbstack</code>. Se conservan siete archivos anteriores y el activo. La compresión comienza en la siguiente rotación. Los logs vacíos no se rotan; los ausentes se toleran.
    </td>
  </tr>
</table>

### NetBIOS

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      NetBIOS is a legacy protocol with security limitations, among them unauthenticated name resolution and exposure to spoofing and name poisoning attacks, such as NBT-NS poisoning.<br><br>For this reason, NetBIOS remains disabled by default through <code>disable netbios = yes</code> in <code>smb.conf</code>, and the installer offers no option to enable it.<br><br>Environments that need compatibility with legacy Windows clients must enable NetBIOS manually after the installation.
    </td>
    <td style="width: 50%; vertical-align: top;">
      NetBIOS es un protocolo legado que presenta limitaciones de seguridad, entre ellas la resolución de nombres sin autenticación y la exposición a ataques de suplantación y envenenamiento de nombres, como NBT-NS poisoning.<br><br>Por este motivo, NetBIOS permanece deshabilitado de forma predeterminada mediante <code>disable netbios = yes</code> en <code>smb.conf</code>, y el instalador no ofrece ninguna opción para activarlo.<br><br>Los entornos que necesiten compatibilidad con clientes Windows antiguos deben habilitar NetBIOS manualmente después de la instalación.
    </td>
  </tr>
</table>

```bash
# Enable NetBIOS in smb.conf
sudo sed -i 's/^\s*disable netbios\s*=.*/   disable netbios = no/' /etc/samba/smb.conf
sudo sed -i "s/^;\s*netbios name\s*=.*/   netbios name = YOUR_HOSTNAME/" /etc/samba/smb.conf

# Start nmbd
sudo systemctl enable --now nmbd.service
sudo systemctl restart smbd

# Open the required ports (adjust IFACE to your Samba interface)
sudo iptables -A INPUT   -i IFACE -p udp -m multiport --dports 137,138 -j ACCEPT
sudo iptables -A FORWARD -i IFACE -p udp -m multiport --dports 137,138 -j ACCEPT
sudo iptables -A INPUT   -i IFACE -p tcp --dport 139 -j ACCEPT
sudo iptables -A FORWARD -i IFACE -p tcp --dport 139 -j ACCEPT

# Optional: rotate nmbd's log
sudo tee -a /etc/logrotate.d/samba > /dev/null <<'EOF'
/var/log/samba/log.nmbd {
    weekly
    missingok
    rotate 7
    postrotate
        systemctl reload nmbd 2>/dev/null || true
    endscript
    compress
    delaycompress
    notifempty
}
EOF
```

### Scheduled Tasks

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      Every cron entry of the project lives in <code>/etc/cron.d/smbstack</code>. The shared watchdog has its own file, <code>/etc/cron.d/serviceswatch</code>. <code>smbsetup.sh</code>, <code>tools/smbreport.sh</code> and <code>tools/smbbk.sh</code> add or remove their own line in that file.<br><br>Each line names the user that runs the task, as required by the <code>/etc/cron.d</code> format. The scripts add or remove only their own entries in <code>/etc/cron.d/smbstack</code>.<br><br><code>--uninstall</code> deletes the file.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Todas las entradas de cron del proyecto viven en <code>/etc/cron.d/smbstack</code>. El vigilante compartido tiene su propio archivo, <code>/etc/cron.d/serviceswatch</code>. <code>smbsetup.sh</code>, <code>tools/smbreport.sh</code> y <code>tools/smbbk.sh</code> agregan o eliminan su propia línea en ese archivo.<br><br>Cada línea indica el usuario que ejecutará la tarea, como requiere el formato de <code>/etc/cron.d</code>. Los scripts agregan o eliminan únicamente sus propias entradas en <code>/etc/cron.d/smbstack</code>.<br><br><code>--uninstall</code> elimina el archivo.
    </td>
  </tr>
</table>

### Web Interface

#### Main Menu

[![smbstack-main](./img/smbstack-main.png)](https://github.com/maravento/smbstack)

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      Each view can be opened in two ways: <ul> <li><code>http://localhost:3092/?tab=shared</code>, <code>?tab=audit</code> or <code>?tab=report</code>: opens the panel on the corresponding tab and keeps the tab bar visible.</li> <li><code>http://localhost:3092/shared/</code>, <code>/audit/</code> or <code>/report/</code>: opens only the selected view, without the tab bar.</li> </ul> Both forms of access are valid.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Cada vista puede abrirse de dos maneras: <ul> <li><code>http://localhost:3092/?tab=shared</code>, <code>?tab=audit</code> o <code>?tab=report</code>: abre el panel en la pestaña correspondiente y mantiene visible la barra de pestañas.</li> <li><code>http://localhost:3092/shared/</code>, <code>/audit/</code> o <code>/report/</code>: abre únicamente la vista seleccionada, sin la barra de pestañas.</li> </ul> Ambas formas de acceso son válidas.
    </td>
  </tr>
</table>

#### SMBaudit

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      The audit view is one of the three tabs of the web panel. It is accessed through <code>http://localhost:3092/?tab=audit</code>.<br><br>The audit view reads <code>/var/log/samba/log.audit</code> and its rotated files. <code>smbapi.php</code> returns the records as JSON. The maximum number returned per request is set by <code>MAX_LOG_LINES</code> in <code>smbstack.env</code>.<br><br>Date, IP, action and text filters are applied in the browser to the records already received. You can view the results in pages of 50, 100, 200 or 500 records.<br><br>The <strong>Export PDF</strong> button opens the browser's print window with three columns: date and time, IP and file. You can save or print the document there; the server does not generate the PDF.
    </td>
    <td style="width: 50%; vertical-align: top;">
      La vista de auditoría es una de las tres pestañas del panel web. Se accede mediante <code>http://localhost:3092/?tab=audit</code>.<br><br>La vista consulta <code>/var/log/samba/log.audit</code> y sus archivos rotados. <code>smbapi.php</code> lee los registros y los entrega en formato JSON. El máximo por petición se configura con <code>MAX_LOG_LINES</code> en <code>smbstack.env</code>.<br><br>Los filtros de fecha, IP, acción y texto se aplican en el navegador a los registros recibidos. Puedes ver los resultados en páginas de 50, 100, 200 o 500 registros.<br><br>El botón <strong>Exportar PDF</strong> abre la ventana de impresión del navegador con tres columnas: fecha y hora, IP y archivo. Desde allí puedes guardar o imprimir el documento; el servidor no genera el PDF.
    </td>
  </tr>
</table>

[![smbaudit](./img/smbaudit.png)](https://github.com/maravento/smbstack)

[![smbstack-botton](./img/smbstack-botton.png)](https://github.com/maravento/smbstack)

#### SMBshared

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      The web panel is an Apache VirtualHost listening on port <code>3092</code>. It is accessed through <code>http://localhost:3092/</code> and has three tabs: <strong>Shared</strong>, <strong>Audit</strong> and <strong>Report</strong>. Each tab corresponds to a separate page, which <code>index.php</code> loads inside a frame.<br><br>The <strong>Shared</strong> tab displays the contents of the shared folder. From there a document can be opened, downloaded or moved to the recycle bin.<br><br>The root of the shared folder is read-only: you cannot upload files, create folders or delete items there. These actions are available inside subfolders.<br><br>Apache runs the panel as the <code>www-data</code> user, which receives read and write permissions on the shared folder through an ACL set during the installation.<br><br>The light and dark themes are selected from the top bar. The selection is stored in the browser and applied to the three tabs.<br><br>The interface is shown in Spanish when the browser's main language is Spanish, and in English otherwise. There is no manual selector.
    </td>
    <td style="width: 50%; vertical-align: top;">
      El panel web es un VirtualHost de Apache que escucha en el puerto <code>3092</code>. Se accede mediante <code>http://localhost:3092/</code> y tiene tres pestañas: <strong>Compartido</strong>, <strong>Auditoría</strong> e <strong>Informe</strong>. Cada pestaña corresponde a una página independiente, que <code>index.php</code> carga dentro de un marco.<br><br>La pestaña <strong>Compartido</strong> muestra el contenido de la carpeta compartida. Desde allí se puede abrir un documento, descargarlo o moverlo a la papelera de reciclaje.<br><br>La raíz de la carpeta compartida es de solo lectura: desde allí no puedes subir archivos, crear carpetas ni eliminar elementos. Estas acciones están disponibles dentro de las subcarpetas.<br><br>Apache ejecuta el panel como el usuario <code>www-data</code>, que recibe permisos de lectura y escritura sobre la carpeta compartida mediante una ACL establecida durante la instalación.<br><br>Los temas claro y oscuro se seleccionan desde la barra superior. La selección se guarda en el navegador y se aplica a las tres pestañas.<br><br>La interfaz se muestra en español cuando el idioma principal del navegador es español, y en inglés en los demás casos. No hay selector manual.
    </td>
  </tr>
</table>

[![smbshared](./img/smbshared.png)](https://github.com/maravento/smbstack)

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <ul> <li>Inside a subfolder, the toolbar allows uploading one or more files, creating folders and reloading the view. Each operation is recorded in the audit log together with the client's IP address.</li> <li>Images and PDF files open in a modal through the <strong>Preview</strong> button, without being downloaded. For the remaining file types, the <strong>View</strong> button is kept, which opens the file in a new tab.</li> <li>Use the file selector to upload files, or drop files and folders on the upload panel. Folder uploads preserve the folder structure, including empty folders, and keep existing files. A progress bar reports the state of the transfer.</li> <li>Each folder upload uses one request. PHP limits the size of each file (<code>upload_max_filesize</code>), the total request size (<code>post_max_size</code>) and the number of files per request (<code>max_file_uploads</code>). The standard PHP configuration ships with <code>2M</code> per file, <code>8M</code> per request and 20 files per request. The effective limits depend on the server configuration. See Upload Limits.</li> <li>The panel can be installed as a Progressive Web App (PWA) on Chrome, Edge and Safari. Offline, only the app shell is available; access to files requires a connection. Firefox Desktop does not offer the installation option, so the panel works there as a regular web page.</li> </ul>
    </td>
    <td style="width: 50%; vertical-align: top;">
      <ul> <li>Dentro de una subcarpeta, la barra de herramientas permite subir uno o varios archivos, crear carpetas y recargar la vista. Cada operación queda registrada en el registro de auditoría junto con la IP del cliente.</li> <li>Las imágenes y los archivos PDF se abren en un modal mediante el botón <strong>Vista previa</strong>, sin descargarlos. Para los demás tipos de archivo se mantiene el botón <strong>Ver</strong>, que abre el archivo en una pestaña nueva.</li> <li>Usa el selector para subir archivos o suelta archivos y carpetas sobre el panel de subida. La subida conserva la estructura, incluidas las carpetas vacías, y respeta los archivos existentes. Una barra de progreso informa del estado de la transferencia.</li> <li>Cada subida de carpeta usa una sola petición. PHP limita el tamaño de cada archivo (<code>upload_max_filesize</code>), el tamaño total de la petición (<code>post_max_size</code>) y la cantidad de archivos por petición (<code>max_file_uploads</code>). La configuración estándar de PHP establece <code>2M</code> por archivo, <code>8M</code> por petición y 20 archivos por petición. Los límites efectivos dependen de la configuración del servidor. Consulta Upload Limits.</li> <li>Puedes instalar el panel como aplicación web progresiva (PWA) en Chrome, Edge y Safari. Sin conexión solo queda disponible la estructura de la aplicación; para acceder a los archivos se necesita conexión. Firefox para escritorio no ofrece la opción de instalación, por lo que el panel funciona allí como una página web normal.</li> </ul>
    </td>
  </tr>
</table>

[![smbstack-files](./img/smbstack-files.png)](https://github.com/maravento/smbstack)

##### Upload Limits

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      The web panel supports uploading individual files and entire folders. By default, each request accepts up to 20 files, with a limit of 2 MiB per file and 8 MiB per request. Files in subfolders count toward these limits. To raise the limits for SMBStack, edit the three example values in the command below.
    </td>
    <td style="width: 50%; vertical-align: top;">
      El panel web permite subir archivos sueltos y carpetas completas. Por defecto, cada petición admite hasta 20 archivos, con un límite de 2 MiB por archivo y 8 MiB por petición. Los archivos de las subcarpetas cuentan para esos límites. Para aumentarlos en SMBStack, cambia los tres valores de ejemplo del comando.
    </td>
  </tr>
</table>

| Value | Description | Descripción |
|---:|---|---|
| 32 MiB | Maximum size of each file. | Tamaño máximo de cada archivo. |
| 64 MiB | Maximum size of the entire request, including all files and form data. Use a value greater than the per-file limit. | Tamaño máximo de toda la petición, incluidos los archivos y los datos del formulario. Usa un valor mayor que el límite por archivo. |
| 50 | Maximum number of files per request, including files in subfolders. | Cantidad máxima de archivos por petición, incluidos los de las subcarpetas. |

```bash
upload_file_mib=32
upload_request_mib=64
upload_file_count=50

sudo tee /etc/smbstack/upload-limits.conf >/dev/null <<EOF
php_admin_flag file_uploads On
php_admin_value upload_max_filesize ${upload_file_mib}M
php_admin_value post_max_size ${upload_request_mib}M
php_admin_value max_file_uploads ${upload_file_count}
LimitRequestBody $((upload_request_mib * 1024 * 1024))
EOF
sudo apache2ctl configtest && sudo systemctl reload apache2
```

> If the limits do not take effect on an existing installation, open `/etc/apache2/sites-available/smbweb.conf` with `sudoedit`. Inside `<Location /shared>`, add `IncludeOptional /etc/smbstack/upload-limits.conf` before `</Location>` if missing. Validate the configuration and reload Apache using the last line of the command. These limits apply to uploads.
>
> Si los límites no se aplican en una instalación existente, abre `/etc/apache2/sites-available/smbweb.conf` con `sudoedit`. Dentro de `<Location /shared>`, añade `IncludeOptional /etc/smbstack/upload-limits.conf` antes de `</Location>` si falta. Valida la configuración y recarga Apache con la última línea del comando. Estos límites se aplican a las subidas.

##### Download Limits

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      The web panel downloads one file at a time. You can select several files and start all of their downloads with one button.
    </td>
    <td style="width: 50%; vertical-align: top;">
      El panel web descarga los archivos uno a uno. Puedes seleccionar varios e iniciar sus descargas con un solo botón.
    </td>
  </tr>
</table>

| Button | Description | Descripción |
|---|---|---|
| `Download` | Click the button in the row of the file you want to download. | Pulsa el botón en la fila del archivo que quieres descargar. |
| `Download Selected` | Mark the checkbox next to each file and click the button. Each selected file downloads separately. | Marca la casilla junto a cada archivo y pulsa el botón. Los archivos seleccionados se descargan uno a uno. |

> Your browser may ask you to allow multiple downloads.
>
> El navegador puede pedirte permiso para iniciar varias descargas.

#### SMBreport

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      The report view is the third tab of the web panel. It is accessed through <code>http://localhost:3092/?tab=report</code>.<br><br>It contains three tables: the thirty extensions with the largest total size, the thirty folders whose own files take the most space (files in a subfolder count only for that subfolder), and the fifty largest files, with their full path. The extensions table includes the file count, the average size and the share they represent of the total.<br><br><code>tools/smbreport.sh</code> walks the shared folder as <code>root</code> and saves the results in a JSON file. Cron runs the script daily at 03:00. Because the walk can take several minutes and use the disk while SMB clients are working, it is scheduled outside working hours.<br><br>The view requests the data from <code>smbapi.php</code>; it does not scan the disk. Until <code>smbreport.sh</code> completes its first scan, the tab reports that no report is available.<br><br>The report excludes the recycle bin, so its files do not appear in the tables. The JSON file is also unavailable over HTTP: it does sit inside Apache's web root, but <code>smbweb.conf</code> denies it with a <code>&lt;Files smbreport.json&gt;</code> block, so only <code>smbapi.php</code> reads it directly from disk.
    </td>
    <td style="width: 50%; vertical-align: top;">
      La vista de informe es la tercera pestaña del panel web. Se accede mediante <code>http://localhost:3092/?tab=report</code>.<br><br>Contiene tres tablas: las treinta extensiones con mayor tamaño total, las treinta carpetas cuyos archivos propios ocupan más espacio (los archivos de una subcarpeta cuentan solo para esa subcarpeta) y los cincuenta archivos más grandes, con su ruta completa. La tabla de extensiones incluye el número de archivos, el tamaño promedio y la proporción que representan sobre el total.<br><br><code>tools/smbreport.sh</code> recorre la carpeta compartida como <code>root</code> y guarda los resultados en un archivo JSON. Cron ejecuta el script cada día a las 03:00. Como el recorrido puede tardar varios minutos y usar el disco mientras trabajan los clientes SMB, se programa fuera del horario laboral.<br><br>La vista solicita los datos a <code>smbapi.php</code>; no recorre el disco. Hasta que <code>smbreport.sh</code> complete el primer recorrido, la pestaña indicará que aún no hay un informe disponible.<br><br>El informe no incluye la papelera, por lo que sus archivos no aparecen en las tablas. El archivo JSON tampoco está disponible por HTTP: sí reside dentro de la raíz web de Apache, pero <code>smbweb.conf</code> lo deniega con un bloque <code>&lt;Files smbreport.json&gt;</code>, así que solo <code>smbapi.php</code> lo lee directamente del disco.
    </td>
  </tr>
</table>

| Command | Description | Descripción |
|---|---|---|
| `sudo bash /etc/smbstack/tools/smbreport.sh` | Build the report now | Generar el informe ahora |
| `sudo bash /etc/smbstack/tools/smbreport.sh --install` | Register the daily cron entry | Registrar la entrada diaria en cron |
| `sudo bash /etc/smbstack/tools/smbreport.sh --uninstall` | Remove the cron entry, keeping the report | Quitar la entrada de cron, conservando el informe |

[![smbreport](./img/smbreport.png)](https://github.com/maravento/smbstack)

#### CSRF Protection

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <strong>CSRF protection.</strong> <code>web/smbshared.php</code> has no login by design. Guest access is intentional, but the installer binds Apache to <code>127.0.0.1:3092</code>, so the panel is reachable from the server itself or through a local tunnel, not directly from the LAN.<br><br>What it does have is a per-session token on the four forms that change state: upload, new folder, new file and recycle. A POST is accepted only if the page was actually loaded first.<br><br>This blocks a malicious site from silently auto-submitting a form to your server through a visitor's browser. It does not restrict who can use the browser itself: that is still governed by network reachability, LAN or tunnel.
    </td>
    <td style="width: 50%; vertical-align: top;">
      <strong>Protección CSRF.</strong> <code>web/smbshared.php</code> no tiene login por diseño. El acceso de invitado es intencional, pero el instalador enlaza Apache a <code>127.0.0.1:3092</code>, así que el panel es accesible desde el propio servidor o mediante un túnel local, no directamente desde la LAN.<br><br>Lo que sí tiene es un token por sesión en los cuatro formularios que modifican estado: subir, nueva carpeta, nuevo archivo y papelera. Un POST se acepta solo si la página se cargó antes.<br><br>Esto impide que un sitio malicioso envíe en silencio un formulario a su servidor a través del navegador de un visitante. No restringe quién puede usar el navegador: eso lo sigue gobernando el alcance de red, LAN o túnel.
    </td>
  </tr>
</table>

#### Folder Size Display

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <strong>Folder size display.</strong> The total size shown for the folder being browsed in <code>web/smbshared.php</code> is cached for 30 seconds per path, to avoid re-walking a potentially large subtree on every page load.<br><br>The number can therefore lag up to 30 seconds behind the real content. That is purely cosmetic: quota enforcement is handled independently by <code>smbwatch.sh</code> and its own size checks, not by this displayed value.
    </td>
    <td style="width: 50%; vertical-align: top;">
      <strong>Tamaño de carpeta mostrado.</strong> El tamaño total que se muestra para la carpeta que se está navegando en <code>web/smbshared.php</code> se cachea 30 segundos por ruta, para evitar recorrer un subárbol potencialmente grande en cada carga de página.<br><br>Por eso el número puede quedar hasta 30 segundos desactualizado respecto al contenido real. Es puramente cosmético: el cumplimiento de la cuota lo maneja de forma independiente <code>smbwatch.sh</code> con sus propios chequeos de tamaño, no este valor mostrado.
    </td>
  </tr>
</table>

## ⚠️ WARNING: NETWORK ACCESS

---

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      This project is designed for use on a local network (LAN). It does not include the security hardening needed for direct exposure to the internet. If internet access is required, an on-demand tunnel is recommended instead of opening ports directly. This enables access when needed without leaving the server permanently exposed.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Este proyecto está diseñado para usarse en una red local (LAN). No cuenta con las medidas de seguridad necesarias para exponerlo directamente a Internet. Si se requiere acceso desde Internet, se recomienda utilizar un túnel bajo demanda en lugar de abrir puertos directamente. Así, el acceso se habilita cuando hace falta y el servidor no queda expuesto permanentemente.
    </td>
  </tr>
</table>

**Optional tunnel:**
- [Cloudflare Tunnel with Zero Trust Recommended](https://raw.githubusercontent.com/maravento/vault/master/scripts/bash/cftunnel.sh)

## NOTICE

---

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <strong>This repository</strong>
      <ul>
        <li>May include third-party components.</li>
        <li>Does not accept Pull Requests. Changes must be proposed via Issues.</li>
        <li>This project does not support backward compatibility. New versions may require configuration changes or reinstallation.</li>
        <li>Adding custom tasks to the project's cron file is not recommended because each installation or update rewrites it.</li>
      </ul>
    </td>
    <td style="width: 50%; vertical-align: top;">
      <strong>Este repositorio</strong>
      <ul>
        <li>Puede incluir componentes de terceros.</li>
        <li>No acepta Pull Requests. Los cambios deben proponerse mediante Issues.</li>
        <li>Este proyecto no soporta retrocompatibilidad. Las nuevas versiones pueden requerir cambios de configuración o una reinstalación.</li>
        <li>No se recomienda programar tareas propias en el cron del proyecto, ya que se reescribe en cada instalación o actualización.</li>
      </ul>
    </td>
  </tr>
</table>

## LIMITATIONS

---

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <ul>
        <li>Follows a non-standard workflow. Published commits may be rewritten or removed without notice as part of the debugging and improvement process.</li>
      </ul>
    </td>
    <td style="width: 50%; vertical-align: top;">
      <ul>
        <li>Utiliza un flujo de trabajo no convencional. Los commits publicados pueden ser reescritos o eliminados sin previo aviso como parte del proceso de depuración y mejora.</li>
      </ul>
    </td>
  </tr>
</table>

## SPONSOR THIS PROJECT

---

[![Image](https://raw.githubusercontent.com/maravento/winexternal/master/img/maravento-paypal.png)](https://paypal.me/maravento)

## PROJECT LICENSES

---

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      This project uses a dual-licensing model to balance software freedom with content protection:
    </td>
    <td style="width: 50%; vertical-align: top;">
      Este proyecto utiliza un modelo de licencia dual para equilibrar la libertad del software con la protección del contenido:
    </td>
  </tr>
</table>

| Content | Licensed Under |
|---|---|
|Scripts, Binaries, Infrastructure|[![GPL-3.0](https://img.shields.io/badge/Open_Core-GPLv3-blue.svg?style=for-the-badge&labelWidth=120&logoWidth=20)](LICENSE)|
|RAG, Workers, Specialized Modules, Docs|[![CC](https://img.shields.io/badge/Core_Engine-CC_BY--NC--ND_4.0-lightgrey.svg?style=for-the-badge&labelWidth=120&logoWidth=20)](docs/LICENSE-CC-BY-NC-ND-4.0.md)|

## DISCLAIMER

---

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
