<p align="center">
  <img src="assets/icon-1024.png" width="128" alt="Metanoia Clean">
</p>

<h1 align="center">Metanoia Clean</h1>

<p align="center">
  <b>Limpia tu Mac gratis. Sin suscripciones, sin límites, sin anuncios.</b><br>
  <i>Free, open-source Mac cleaner. No subscriptions, no limits, no ads.</i>
</p>

<p align="center">
  <a href="https://github.com/juanfraguirao/metanoia-clean/releases/latest"><b>⬇️ Descargar / Download (.dmg)</b></a> ·
  macOS 14 Sonoma o superior · Apple Silicon e Intel · <a href="#english">English below</a>
</p>

<p align="center">
  <img src="docs/screenshots/smart-scan.jpg" width="860" alt="Análisis inteligente">
</p>

> **Ya salió la versión 1.0.** Si te sirve, **dale una ⭐ al repositorio**: así más gente la encuentra. ¿Algo falla o se te ocurre una idea? Abre un [issue](https://github.com/juanfraguirao/metanoia-clean/issues/new/choose).

---

## ¿Qué hace?

| | |
|---|---|
| ✨ **Análisis inteligente** | Revisa la basura del sistema y la Papelera en un clic y te muestra qué es seguro limpiar. |
| 🧹 **Basura del sistema** | Cachés, registros, restos de Xcode, cachés de desarrollo (npm, pip, Homebrew…) y de navegadores. |
| 🗑️ **Papelera** | Ve cuánto ocupa y vacíala cuando quieras. |
| 📦 **Archivos grandes y viejos** | Encuentra lo que más espacio ocupa, con vista previa (barra espaciadora). |
| 🌍 **Mapa de espacio** | Un "mundito" interactivo: cada anillo muestra qué carpetas llenan tu disco; haz clic para entrar. |
| 👯 **Duplicados** | Encuentra archivos repetidos (comparación por contenido, SHA-256). |
| 🧩 **Desinstalador** | Borra apps junto con todos sus restos. Las apps protegidas piden tu contraseña de macOS. |
| ⏻ **Ítems de inicio** | Ve qué arranca solo con tu Mac y desactívalo. |
| 🛡️ **Privacidad** | Limpia historial, cookies y cachés de Safari, Chrome, Firefox, Edge, Brave, Arc y Opera (nunca contraseñas ni marcadores). |
| ⚙️ **Mantenimiento** | Liberar RAM, vaciar caché DNS, reindexar Spotlight y más. |
| 📊 **Monitor** | Procesador, memoria, disco, red y batería en vivo, también en la barra de menú. |

<p align="center">
  <img src="docs/screenshots/uninstaller.jpg" width="420" alt="Desinstalador">
  <img src="docs/screenshots/monitor.jpg" width="420" alt="Monitor">
</p>

### Seguridad primero
- **Nada se borra sin tu confirmación.** Todo va a la **Papelera** (puedes recuperarlo); lo único permanente es "Vaciar Papelera", y siempre pregunta antes.
- Una lista de carpetas protegidas que la app **nunca toca**: sistema, iCloud, Mail, Mensajes, Llavero, Documentos, Escritorio, Fotos…
- Sin cuentas, sin telemetría, sin internet (salvo para buscar actualizaciones en GitHub).
- Código abierto: revisa todo lo que hace.

---

## Cómo instalarla

1. **Descarga** el archivo `MetanoiaClean-X.Y.Z.dmg` más reciente desde la página de [versiones (Releases)](https://github.com/juanfraguirao/metanoia-clean/releases/latest).
2. **Ábrelo** y **arrastra Metanoia Clean a la carpeta Aplicaciones**.
3. **Ábrela por primera vez.** Como todavía no está firmada por Apple, macOS mostrará un aviso de "desarrollador no identificado":
   - Cierra el aviso.
   - Ve a **Configuración del Sistema → Privacidad y seguridad**, baja hasta el final y haz clic en **"Abrir de todos modos"**.
   - Confirma con tu contraseña. Solo pasa la primera vez.
4. **Dale "Acceso total al disco"** para que pueda revisar todo (Papelera, Safari, Mail…):
   - En la app aparece una tarjeta con el botón **Abrir Configuración del Sistema**.
   - Activa **Metanoia Clean** en la lista (o arrastra el ícono de la app a la lista) y presiona **Reabrir app**.

**Actualizaciones:** la app te avisa sola cuando hay una versión nueva y se actualiza con un clic.

## Apoya el proyecto 💛

Metanoia Clean es gratis. **Tu donación nos ayuda a seguir desarrollando más apps gratuitas.**

<p><a href="https://link.mercadopago.com.mx/metanoiastudio"><b>Donar con Mercado Pago</b></a></p>

## Compilar desde el código

Requiere Xcode 16 o superior.

```bash
git clone https://github.com/juanfraguirao/metanoia-clean.git
cd metanoia-clean
swift test            # pruebas
scripts/build-app.sh  # crea build/Metanoia Clean.app y el .dmg
```

Más detalles en [ARCHITECTURE.md](ARCHITECTURE.md) y [RELEASING.md](RELEASING.md).

## Contribuir

¡Toda ayuda cuenta! Traducciones, reportes de errores, ideas o código. Lee [CONTRIBUTING.md](CONTRIBUTING.md) y busca los issues con la etiqueta [`good first issue`](https://github.com/juanfraguirao/metanoia-clean/labels/good%20first%20issue) para empezar.

---

<a id="english"></a>

## English

**Metanoia Clean** is a free, open-source, native macOS cleaner (SwiftUI) by [Studio Metanoia](https://juanfragh.com/studiometanoia). The app is available in English and Spanish (it follows your Mac's language).

**Features:** Smart Scan, System Junk, Trash, Large & Old Files (with Quick Look), Space Lens (an interactive "little world" sunburst of your disk), Duplicates (content hash), Uninstaller with leftovers (admin-protected apps ask for your macOS password), Login Items, Browser Privacy (never touches passwords or bookmarks), Maintenance tasks, and a live Monitor with a menu bar panel.

**Safety:** nothing is deleted without your confirmation; everything goes to the Trash (only "Empty Trash" is permanent and always asks first). A protected-folders policy keeps the system, iCloud, Mail, Messages, Keychain, Documents, Desktop and Photos off-limits. No accounts, no telemetry.

### Install
1. Download the latest `MetanoiaClean-X.Y.Z.dmg` from [Releases](https://github.com/juanfraguirao/metanoia-clean/releases/latest).
2. Open it and drag **Metanoia Clean** to **Applications**.
3. First launch: macOS warns about an unidentified developer (the app isn't notarized yet). Go to **System Settings → Privacy & Security** and click **Open Anyway**.
4. Grant **Full Disk Access** when the app asks (button in the app → enable Metanoia Clean → **Reopen app**).

The app checks GitHub for updates and installs them with one click.

**Contribute:** translations, bug reports, ideas and code are all welcome. See [CONTRIBUTING.md](CONTRIBUTING.md) and the [`good first issue`](https://github.com/juanfraguirao/metanoia-clean/labels/good%20first%20issue) label. If the app helps you, a ⭐ helps others find it.

**Support:** Metanoia Clean is free — donations help us keep building more free apps: [Mercado Pago](https://link.mercadopago.com.mx/metanoiastudio).

---

<p align="center">
  Hecho por / Made by <a href="https://juanfragh.com/studiometanoia"><b>Studio Metanoia</b></a> · <a href="LICENSE">MIT License</a><br>
  <sub>Metanoia Clean is an independent project and is not affiliated with Apple or with any other cleaning app or its makers.</sub>
</p>
