# Contribuir a Metanoia Clean · Contributing

¡Gracias por querer ayudar! · Thanks for helping out!

## Formas de ayudar · Ways to help

- **Reportar errores · Report bugs:** abre un [issue](https://github.com/juanfraguirao/metanoia-clean/issues/new/choose) con tu versión de macOS y los pasos para repetirlo.
- **Ideas · Feature ideas:** cuéntanos qué te gustaría que hiciera la app.
- **Traducciones · Translations:** los textos viven en `Sources/MetanoiaClean/Resources/<idioma>.lproj/Localizable.strings`. Copia `en.lproj`, tradúcelo y abre un pull request.
- **Código · Code:** busca issues con la etiqueta `good first issue`.

## Preparar el proyecto · Setup

Requiere macOS 14+ y Xcode 16+.

```bash
git clone https://github.com/juanfraguirao/metanoia-clean.git
cd metanoia-clean
swift build
swift test
scripts/check-strings.sh   # verifica que ES y EN tengan las mismas claves
```

Lee [ARCHITECTURE.md](ARCHITECTURE.md) para entender cómo está organizado.

## Reglas · Ground rules

1. **La seguridad es lo primero · Safety first.** Nada se borra sin confirmación y todo va a la Papelera. No toques la lista de carpetas protegidas (`SafetyPolicy`) sin explicarlo en el PR.
2. **Sin telemetría ni cuentas · No telemetry, no accounts.**
3. **Cada texto visible va en ES y EN · Every visible string goes in both `es.lproj` and `en.lproj`.**
4. Un cambio por pull request, con pruebas cuando aplique · One change per PR, with tests when it makes sense.

Al contribuir aceptas que tu aporte se publique bajo la [licencia MIT](LICENSE) · By contributing you agree your work is released under the MIT License.
