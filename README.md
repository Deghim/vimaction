# vimaction

App nativa de macOS para hacer clic en cualquier elemento visible escribiendo las letras de su etiqueta.

**Versión modificada de [Keyfari](https://github.com/hodgekou/keyfari)** (26 de diciembre de 2026). Keyfari es obra de hodgekou y colaboradores, y deriva en parte de [Vimac](https://github.com/nchudleigh/vimac), Copyright © 2019–2021 Dexter Leng. Se distribuye bajo la [licencia GPL-3.0](LICENSE).

## Uso

Pulsa **⇧⌘Espacio**, escribe las letras de la etiqueta y pulsa **Esc** para salir.

| En la última letra | Acción |
| --- | --- |
| Sin modificador | Clic |
| Mayúsculas | Clic derecho |
| Comando | Doble clic |
| Control | Comando + clic |

## Compilar

Requiere macOS 14 o posterior en un Mac con Apple silicon.

    scripts/bundle.sh release

La app queda en `build/vimaction.app`. La identidad de firma se indica con `VIMACTION_SIGN_IDENTITY`; sin ella, la firma es ad hoc.

Necesita el permiso de Accesibilidad y, para etiquetar el texto en pantalla, el de Grabación de pantalla.
