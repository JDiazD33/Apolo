# Apolo

Analizador de almacenamiento para macOS 15 o posterior hecho en Swift y SwiftUI. Los análisis se procesan localmente, sin servidor ni dependencias de terceros.

## Uso

- **Escanear Mac** analiza el volumen de arranque. Ubicaciones destaca carpetas habituales, Explorador permite recorrer el árbol y Archivos grandes muestra hasta 200 archivos por espacio asignado.
- **Elegir carpeta** (⌘O) y arrastrar una carpeta a la ventana permiten limitar el análisis. Haz doble clic para explorar una carpeta o mostrar un archivo en el Finder. El filtro busca en la vista actual.
- **Xcode y simuladores** analiza los directorios de desarrollo y consulta `xcrun simctl list --json`. Distingue versiones sin dispositivos asociados de dispositivos no disponibles. Administra las versiones en Xcode › Settings › Components.
- **Permisos de acceso** permite abrir los ajustes de macOS. Selecciona la copia que utilizas de Apolo en Privacidad y seguridad › Acceso total al disco y vuelve a abrirla si macOS lo pide. El panel de acceso comprueba la lectura de Mensajes, Safari, Mail y Papelera desde la copia en ejecución. Si vienes de la versión 1.0, quita la entrada anterior y vuelve a añadir la copia instalada en ~/Applications al cambiar de firma. Puedes verificar de nuevo al regresar de Ajustes.

## Alcance y borrado

El escáner usa metadatos y bloques asignados. No sigue enlaces simbólicos ni atraviesa otros volúmenes. Omite elementos marcados como no descargados y evita contar dos veces enlaces físicos. Los clones de APFS, instantáneas, datos purgables y permisos pueden hacer que los totales difieran del espacio recuperable. El signo + identifica tamaños parciales. Los nombres se consultan al abrir una carpeta y los tamaños de carpetas corresponden al último análisis. Usa ⌘R para actualizar.

Selecciona un elemento para revisar su ruta y las acciones disponibles. Apolo pide confirmación para la Papelera y exige escribir ELIMINAR para el borrado permanente de elementos admitidos. Las acciones sobre carpetas incluyen sus contenidos. La sincronización puede propagar cambios a otros dispositivos. Para conservar un archivo en iCloud Drive y liberar la copia local, usa Eliminar descarga en el Finder.

La barra lateral tiene un ancho fijo. Seleccionar una fila muestra la ruta, una explicación y las acciones disponibles en el panel inferior. Usa **Mover a la Papelera** para retirar el elemento seleccionado. Si se admite borrado permanente, aparece en el menú de más acciones. Las apps de /Applications, los datos de desarrollo admitidos y los resultados de limpieza solo pueden ir a la Papelera.

### Xcode y simuladores

Apolo distingue `~/Library/Developer/DeveloperDiskImages` de tu cuenta y `/Library/Developer/DeveloperDiskImages` compartida. Cierra Xcode y Simulator antes de hacer cambios. Para enviar las imágenes a la Papelera, confirma la ruta y escribe `MOVER`. Eliminar la copia compartida afecta a otros usuarios y puede requerir reinstalar componentes de depuración. Si el sistema rechaza la operación, el botón **Mostrar en el Finder** permite revisar la ubicación y solicitar el traslado con ⌘⌫. Los archivos internos de cada plataforma compartida se gestionan como una unidad. Los datos de dispositivos simulados y componentes de sistema siguen gestionándose desde Xcode.

## Desarrollo

Abre `Apolo.xcodeproj` en Xcode y ejecuta el esquema Apolo. También puedes usar `make build` para generar `build/Apolo.app` con firma local, `make run` para compilar y abrir, y `make test` para probar el motor en directorios temporales. El paquete Swift corresponde a las pruebas y al motor. El proyecto de Xcode incluye la interfaz gráfica.

Usa `make install` para instalar la aplicación en `~/Applications`. Por defecto se utiliza una firma ad hoc. Si tienes un certificado de desarrollo, puedes definir `SIGN_IDENTITY` en un archivo local llamado `.local-signing.mk`, excluido del repositorio. Al cambiar de firma, macOS puede pedirte que vuelvas a conceder los permisos.

## Limpieza en Apolo 1.2

La barra lateral permite analizar las cachés generales y del contenedor de Safari, temporales de usuario sin cambios en siete días, registros y diagnósticos de más de 30 días, y cachés de Node.js, npm, npx, nvm, Yarn, pnpm y Homebrew. La opción **Buscar node_modules** recorre hasta nueve niveles de la carpeta elegida, excluyendo carpetas ocultas y algunos directorios de compilación. Comprueba los archivos del proyecto antes de ofrecer mover las dependencias a la Papelera.

**Posibles residuos** identifica nombres con formato de identificador de aplicación sin una app registrada y con al menos 30 días de antigüedad. Puede haber falsos positivos. Para mover preferencias o datos de Application Support identificados como posibles residuos, confirma con `MOVER`. Apolo comprueba otra vez la app asociada y el estado de los archivos antes del traslado. Puede haber configuraciones o documentos personales. Revisa siempre la ruta y conserva la copia en la Papelera hasta comprobar que ya no necesitas el contenido. El panel de limpieza solo ofrece mover elementos aptos a la Papelera tras confirmar, uno por uno. No vacía la Papelera, no ejecuta gestores de paquetes y no elimina versiones de Node.js ni fórmulas instaladas. Cierra las apps y procesos relacionados antes de actuar.
