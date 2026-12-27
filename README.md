# vimaction

App nativa de macOS para hacer clic en cualquier elemento visible escribiendo las letras de su etiqueta.

Versión modificada de [Keyfari](https://github.com/hodgekou/keyfari), de hodgekou (diciembre de 2026). [Licencia GPL-3.0](LICENSE).

![Etiquetas sobre una ventana del Finder](docs/imagenes/finder.png)

## Qué hace

Al pulsar el atajo, vimaction coloca una etiqueta de una o varias letras sobre cada elemento en el que se puede hacer clic: botones, enlaces, menús, iconos del Dock, extras de la barra de menús, notificaciones y texto reconocido en pantalla. Al escribir las letras de una etiqueta, hace clic en ese elemento.

## Para quién es

Para quien quiere usar el Mac sin levantar las manos del teclado, ya sea por comodidad, por rapidez o porque usar el ratón le resulta difícil.

## Requisitos

- Mac con Apple silicon.
- macOS 14 o posterior.
- Xcode o las herramientas de línea de comandos de Xcode, con Swift 6.

## Instalación desde el código fuente

No hay ninguna descarga publicada: hay que compilar la app.

1. Instala las herramientas de línea de comandos, si no las tienes:

       xcode-select --install

2. Descarga el código:

       git clone https://github.com/Deghim/vimaction.git
       cd vimaction

3. Compila y firma la app:

       scripts/bundle.sh release

4. Cópiala a la carpeta Aplicaciones y ábrela:

       cp -R build/vimaction.app /Applications/
       open /Applications/vimaction.app

5. Concede los permisos que se describen abajo.

La app no aparece en el Dock: se muestra como un icono en la barra de menús. Desde ese menú puedes activar «Abrir al iniciar sesión» y salir.

### Firma estable

Sin indicar nada, la app se firma ad hoc, y la firma cambia en cada compilación. Por eso macOS puede volver a pedir los permisos después de recompilar. Para evitarlo, crea un certificado de firma de código autofirmado en Acceso a Llaveros (Asistente para Certificados, «Crear un certificado», tipo «Firma de código») e indica su nombre al compilar:

    VIMACTION_SIGN_IDENTITY="Nombre del certificado" scripts/bundle.sh release

## Permisos

Se conceden en **Ajustes del Sistema > Privacidad y seguridad**.

| Permiso | Para qué se usa | Sin él |
| --- | --- | --- |
| Accesibilidad | Leer los elementos de las apps, capturar el teclado mientras hay etiquetas y hacer clic. | La app no funciona. |
| Grabación de pantalla | Capturar la ventana activa para reconocer el texto que la app no expone. | No se etiqueta el texto en pantalla. |

Después de conceder la Grabación de pantalla, sal de la app y vuelve a abrirla.

## Uso

Pulsa **⇧⌘Espacio**, espera a que aparezcan las etiquetas y escribe las letras de la que quieras.

| Tecla | Efecto |
| --- | --- |
| ⇧⌘Espacio | Muestra las etiquetas. Si ya están visibles, las cierra. |
| Letras de la etiqueta | Reducen las etiquetas y, con la última, hacen clic. |
| Mayúsculas + última letra | Clic derecho. |
| Comando + última letra | Doble clic. |
| Control + última letra | Comando + clic (por ejemplo, abrir un enlace en otra pestaña). |
| Suprimir | Borra la última letra escrita. |
| Espacio | Trae al frente las etiquetas que quedan tapadas por otras. |
| Esc o Control + [ | Cierra las etiquetas. |
| Otras teclas sin modificadores | No hacen nada ni llegan a la app. |
| Otros atajos con Comando, Control u Opción | Cierran las etiquetas y llegan a la app. |

Si escribes la etiqueta sin haber soltado todavía las teclas del atajo, esas teclas no cuentan: es un clic normal. Para usarlas como modificador, suéltalas y vuelve a pulsarlas.

Las etiquetas también se cierran solas al hacer clic con el ratón, al cambiar de app o de espacio, al reposar el equipo o las pantallas, al cambiar la configuración de pantallas, al activarse la entrada segura y tras 10 segundos sin escribir.

![Etiquetas en Ajustes del Sistema](docs/imagenes/ajustes.png)

![Etiquetas en Safari](docs/imagenes/safari.png)

![Etiquetas en una app de Electron](docs/imagenes/electron.png)

### Mission Control

Con Mission Control abierto, el mismo atajo etiqueta las ventanas y los escritorios. Las flechas y el resto de las teclas sin modificadores siguen controlando Mission Control.

![Etiquetas en Mission Control](docs/imagenes/mission-control.png)

## Configuración

La app lee `~/.config/vimaction/config.json` al abrirse y lo crea con los valores por defecto si no existe. Después de editarlo, sal de la app y vuelve a abrirla.

```json
{
  "shortcut": "shift+cmd+space",
  "alphabet": "asdfghjkl",
  "labelSize": 11
}
```

| Campo | Qué es | Valores admitidos |
| --- | --- | --- |
| `shortcut` | Atajo que muestra las etiquetas. | Uno o varios de `cmd`, `shift`, `option` (o `alt`) y `ctrl`, unidos con `+` a una tecla: una letra, un número, un signo, `space`, `return` o `tab`. Debe incluir `cmd`, `option` o `ctrl`. |
| `alphabet` | Letras con las que se forman las etiquetas. | Al menos 6 letras de la «a» a la «z», sin repetir. |
| `labelSize` | Tamaño de la letra de las etiquetas, en puntos. | Un número de 8 a 32. |

Si un campo no es válido o no se reconoce, la app avisa, dice cuál es y usa su valor por defecto. Un campo que falta usa su valor por defecto sin avisar. Las teclas se identifican por su posición en un teclado ANSI.

## Cómo funciona

1. Al pulsar el atajo, la app captura el teclado.
2. A la vez, lee por la API de accesibilidad la ventana activa, los menús abiertos, la barra de menús, el Dock, las notificaciones y las demás ventanas visibles, y reconoce el texto de la ventana activa con Vision.
3. Muestra todas las etiquetas de una sola vez, unos 130 ms después del atajo como máximo, para que estén en pantalla antes de 150 ms (objetivo de diseño). Lo que no esté listo se queda sin etiqueta, y el registro indica qué fuente faltó y por cuánto. La ventana activa tiene prioridad: dispone de hasta unos 140 ms y, si aun así no termina, se etiqueta lo que ya se haya leído.
4. Al completar una etiqueta, hace clic con una acción de accesibilidad cuando el elemento la admite; si no, o si falla, mueve el puntero y hace clic.

Para leer algunas apps, vimaction les activa `AXManualAccessibility`, que las apps de Electron necesitan para exponer su contenido. En esas apps, la accesibilidad sigue activada hasta que sales de ellas, lo que puede aumentar su uso de CPU y de memoria. Si aun así la ventana activa no expone nada, activa `AXEnhancedUserInterface` solo en esa app y lo deja activado hasta que sales de ella o de vimaction. En esas apps, algunos gestores de ventanas pueden colocar mal las ventanas, y el primer uso puede no mostrar nada: la app avisa de que está activando su accesibilidad y hay que volver a pulsar el atajo.

## Privacidad

Todo se queda en tu Mac. La app no usa la red.

- Las capturas de pantalla se procesan en memoria y no se guardan.
- Para que un elemento conserve su etiqueta, la app guarda en sus preferencias el identificador de la app, el tipo y el texto (o la posición) de los elementos en los que has hecho clic, y la etiqueta usada. Para borrarlo, sal primero de vimaction y después ejecuta `defaults delete io.github.deghim.vimaction`.
- El archivo de configuración solo contiene los tres campos de arriba.

## Problemas frecuentes

| Síntoma | Qué probar |
| --- | --- |
| El atajo no hace nada | Comprueba que la app esté abierta (icono en la barra de menús) y que otra app no use el mismo atajo. |
| Dice que falta un permiso que ya concediste | Quita vimaction de la lista en Privacidad y seguridad, y añádela de nuevo. Ocurre al recompilar con firma ad hoc. |
| No hay etiquetas sobre el texto | Concede la Grabación de pantalla y vuelve a abrir la app. |
| Faltan etiquetas la primera vez en una app | Cierra las etiquetas y vuelve a pulsar el atajo: la app puede tardar en exponer sus elementos. |
| No aparecen etiquetas en un campo de contraseña | Es intencionado: con la entrada segura activa no se puede capturar el teclado. |

Para ver el registro, incluidos los tiempos de cada fuente:

    log stream --predicate 'subsystem == "io.github.deghim.vimaction"'

## Limitaciones conocidas

- Una app lenta en responder puede quedarse con parte de sus elementos sin etiqueta, porque no se añaden después; lo mismo pasa con el texto de una ventana recién abierta.
- Si el texto de una ventana no llega a tiempo, la app baja la resolución de su captura y, tras tres veces seguidas, deja de leer su texto hasta que la ventana cambie de tamaño.
- El texto solo se reconoce en la ventana activa y con el nivel rápido de Vision, que puede fallar con letra pequeña. La captura se limita a 2560 x 1440 píxeles en total.
- Algunas apps dicen haber aceptado una acción de accesibilidad y no hacen nada.
- La interfaz está solo en español.

## Compilar y probar

    swift build -Xswiftc -warnings-as-errors
    scripts/test.sh
    scripts/lint.sh

## Créditos y licencia

Parte del código deriva de [Vimac](https://github.com/nchudleigh/vimac), Copyright © 2019–2021 Dexter Leng. vimaction se distribuye bajo la [licencia GPL-3.0](LICENSE).
