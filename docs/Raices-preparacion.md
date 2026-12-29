# Abre Raíces en Codex desde VS Code

El paquete incluye el código inicial de Flutter y Supabase, el encargo para completar la aplicación, las reglas del repositorio y la configuración pública de Supabase. El destino es [delalunacol-arch/app_alvarez](https://github.com/delalunacol-arch/app_alvarez), que estaba vacío al preparar el paquete.

## 1. Abre la carpeta correcta

1. Si todavía no tienes la carpeta clonada, en VS Code presiona **Ctrl + Shift + P**, elige **Git: Clone** y usa `https://github.com/delalunacol-arch/app_alvarez.git`.
2. Extrae el ZIP en la carpeta clonada. En VS Code abre la carpeta donde queden `AGENTS.md`, `pubspec.yaml`, `lib/`, `supabase/` y `docs/`. Si ya copiaste o modificaste el código anteriormente, conserva ese trabajo y agrega únicamente los archivos de contexto actualizados.
3. Abre la extensión de **Codex** en VS Code e inicia una sesión local con esa carpeta abierta. En una sesión de nube, las rutas de tu disco D: y las herramientas instaladas en tu PC quedan fuera del entorno de ejecución. [Uso de Codex en el IDE](https://learn.chatgpt.com/docs/ide)

## 2. Pega esta instrucción en Codex

~~~text
Lee AGENTS.md, README.md y docs/Raices-prompt.md. El proyecto es Raíces, en el repositorio delalunacol-arch/app_alvarez. Trabaja en este entorno local de Windows y sobre el código Flutter y Supabase incluido.

Verifica el entorno en PowerShell y ejecuta las pruebas de la base existente. Flutter está en D:\Herramientas\flutter y Android Studio en D:\Herramientas\Android Studio. Ya tengo Python, Git y Docker instalados. Usa config/hosted.json para la configuración pública del proyecto alojado y Supabase local para desarrollo y pruebas.

Implementa todas las fases del encargo, reutilizando lo que ya funciona. Trabaja en el código real, prueba cada fase y actualiza en el README el avance verificable. Continúa con la primera fase incompleta en cada sesión. Antes de publicar una rama conectada a Supabase, aplicar migraciones remotas o desplegar, confirma el proyecto y obtén la autorización correspondiente.
~~~

Codex carga las instrucciones de `AGENTS.md` al iniciar una sesión en la carpeta del proyecto. [Cómo carga las instrucciones Codex](https://learn.chatgpt.com/docs/agent-configuration/agents-md)

## 3. Qué comprobará Codex en tu PC

| Herramienta | Estado y comprobación |
|---|---|
| Git y VS Code | Instalados según el propietario. La sesión de VS Code está iniciada con GitHub. Verificar el origen y el estado de la carpeta. |
| Python | Instalado. Comprobarlo con `py --version` o `python --version` si una utilidad lo necesita. |
| Flutter | Instalado en `D:\Herramientas\flutter`. La base se verificó con Flutter 3.50.4 y Dart 3.14.4. Comprobar la versión que tiene tu PC. |
| Android Studio | Instalado en `D:\Herramientas\Android Studio`. Comprobar por separado la ubicación del SDK de Android, sus herramientas, Java y las licencias. |
| Docker | Instalado. Abrir Docker Desktop y comprobar que `docker version` muestre información del servidor. |
| Node.js y npm | Estado por verificar. El repositorio declara Node.js 20 o posterior para las pruebas SQL y el comando de Supabase CLI con npx. |
| Navegador o teléfono | Comprobar Chrome y un Android por USB o emulador con `flutter devices`. |

Arranque en PowerShell, desde la raíz del proyecto:

~~~powershell
git status --short --branch
git remote -v
node --version
npm --version
docker version
$flutterExe = 'D:\Herramientas\flutter\bin\flutter.bat'
& $flutterExe --version
& $flutterExe doctor -v
& $flutterExe devices
~~~

Si Flutter no encuentra Android Studio, usa `& $flutterExe config --android-studio-dir 'D:\Herramientas\Android Studio'` y vuelve a revisar. Si el problema es el SDK, abre el **SDK Manager** de Android Studio para identificar su ubicación e instalar las herramientas que falten. Si Flutter indica licencias pendientes, ejecuta `& $flutterExe doctor --android-licenses`. La compilación de Raíces apunta a Android y web. [Configuración de Flutter para Android](https://docs.flutter.dev/platform-integration/android/setup)

## 4. Supabase y validación

| Dato | Valor o ubicación |
|---|---|
| Proyecto de Supabase | `app_alvarez` |
| Referencia | `wxmgnnivvuujfhwdpveh` |
| URL | `https://wxmgnnivvuujfhwdpveh.supabase.co` |
| Flutter web y Android con Supabase alojado | `config/hosted.json` ya está incluido y contiene la URL y la clave publicable. Git lo ignora. |
| Supabase local | `npx supabase@3.8.0 start` desde la raíz, con Docker en ejecución. La configuración existente está en `supabase/config.jsonc`. |
| Clave secreta | Retira la anterior expuesta desde **Configuración → Claves API**. Si un backend necesita una nueva, guárdala en su gestor de secretos. Flutter solo necesita la clave publicable. |
| Migraciones alojadas | Después de probar en local, verificar proyecto y rama conectada y revisar un `db push --dry-run` antes de autorizar la aplicación remota. |

Pruebas iniciales que Codex debe ejecutar:

~~~powershell
npm ci
npm test
& $flutterExe pub get
& $flutterExe analyze
& $flutterExe test
& $flutterExe build web --no-wasm-dry-run --dart-define-from-file=config/example.json
& $flutterExe build apk --debug --dart-define-from-file=config/example.json
~~~

El ejemplo anterior verifica que el código compile. Para probar cuentas y permisos de extremo a extremo, arranca Supabase local y prepara cuentas ficticias con las instrucciones del README. Para usar el proyecto alojado desde Chrome una vez que tenga las migraciones autorizadas, ejecuta:

~~~powershell
& $flutterExe run -d chrome --dart-define-from-file=config/hosted.json
~~~

El repositorio ya contiene las dos migraciones iniciales de hogares y bolsillo. Las demás fases se desarrollan con migraciones nuevas y datos ficticios. La integración de GitHub aparece en el panel de Supabase, por lo que antes de publicar código con cambios de base se debe revisar qué rama puede desplegar automáticamente. [Supabase local](https://supabase.com/docs/guides/local-development) · [Migraciones y simulación](https://supabase.com/docs/reference/cli/introduction#supabase-db-push)

## 5. Estado de partida

La base incluye registro e inicio de sesión, invitaciones, perfiles y membresías de hogar, y registro y consulta del bolsillo personal. En la verificación previa pasaron el analizador Flutter, una prueba de interfaz, la compilación web y las pruebas SQL de roles y privacidad. Queda comprobar el flujo con Supabase Auth local y Android, y construir los módulos restantes del encargo. El archivo `docs/Raices-prompt.md` conserva la matriz de permisos, los reportes, las fases del desarrollo y los criterios para comprobar la entrega completa.
