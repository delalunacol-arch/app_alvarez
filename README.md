# Raíces

Base de una aplicación familiar para Android y web. Esta primera entrega incluye inicio de sesión, registro de cuenta, invitaciones de hogar y registro y consulta del bolsillo privado. El alcance completo está en [el encargo de desarrollo](docs/Raices-prompt.md).

Para retomar el proyecto en VS Code usa la [guía de arranque](docs/Raices-preparacion.md). Codex carga las instrucciones de [AGENTS.md](AGENTS.md).

## Alta familiar con aprobación

1. Crea una cuenta personal, confirma el correo e inicia sesión. El perfil y el bolsillo pertenecen solo a esa cuenta. El registro no asigna hogar ni privilegios.
2. Para fundar un hogar, el operador verifica la identidad del primer administrador y ejecuta [bootstrap.sql](supabase/bootstrap.sql) en el editor SQL del proyecto correcto, después de sustituir el correo y el nombre del hogar. No hay autoalta de administradores.
3. El administrador pulsa **Invitar**, indica el correo confirmado y elige miembro o invitado externo. Comparte el código por un canal privado. El código vence en 72 horas y se consume al enviar la solicitud.
4. El destinatario pulsa **Usar código**. Mientras aparece **Solicitud pendiente**, conserva solo su espacio personal. Puede cancelar la solicitud.
5. El administrador abre **Solicitudes de ingreso**, comprueba el correo y el rol y pulsa **Aprobar** o **Rechazar**. Debe confirmar la decisión. El rechazo y la cancelación requieren un código nuevo. El límite de 72 horas se aplica al canje. Una solicitud enviada queda pendiente hasta su resolución.
6. Pulsa **Actualizar hogar** para ver el resultado. La aplicación también consulta al volver al primer plano y cada 45 segundos en la pantalla de inicio. En **Integrantes** se cambian roles y se retira el acceso. **Historial de acceso** muestra los 50 cambios de membresía más recientes. **Mi perfil** permite definir el nombre visible.

La tercera migración reemplaza el canje directo, incluso para clientes anteriores. PostgreSQL comprueba correo confirmado, membresía vigente del administrador, hogar y rol. Impide la autoaprobación y conserva el último administrador. Las membresías activas anteriores se mantienen.

## Pruebas de base de datos

Desde la raíz en la terminal de VS Code con Node.js 20 o posterior:

~~~powershell
npm ci
npm test
~~~

El comando aplica todas las migraciones a una instancia desechable de PostgreSQL ejecutada por PGlite. Usa un modelo mínimo de Supabase Auth para las identidades ficticias. Comprueba invitaciones, privacidad, roles, revocación y acceso anónimo ejecutando SQL con las credenciales de los roles de aplicación.

## Probar con Supabase local

Abre Docker Desktop y ejecuta la CLI desde esta carpeta. El repositorio incluye la configuración local en `supabase/config.jsonc`.

~~~powershell
npx supabase@3.8.0 start
npx supabase@3.8.0 migration up --local
~~~

Si tienes `psql`, ejecuta la prueba sobre el proyecto de desarrollo. El puerto de ejemplo es el predeterminado de Supabase local. Comprueba la URL con `npx supabase@3.8.0 status`.

~~~powershell
psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" -X -v ON_ERROR_STOP=1 -f supabase/tests/access.sql
~~~

Usa cuentas ficticias de Supabase Auth en local. Prepara dos hogares con el procedimiento de alta y utiliza correos distintos para cada invitación. El script de pruebas SQL se revierte al terminar. La sesión en Flutter persiste con Supabase y se cierra desde la barra superior. Configura en Auth la URL de retorno web de tu entorno, por ejemplo `http://127.0.0.1:3000`. El correo de confirmación debe abrir una URL permitida. Después de confirmarlo se puede iniciar sesión en Android.

## Abrir la app

La versión de desarrollo usa Flutter 3.50.4. Después de iniciar Supabase local, consulta sus valores con `npx supabase@3.8.0 status`. Copia `config/example.json` a `config/local.web.json` y pon allí la URL y la clave **pública** (publishable o anon) del entorno local.

~~~powershell
flutter pub get
flutter run -d chrome --web-hostname=127.0.0.1 --web-port=3000 --dart-define-from-file=config/local.web.json
~~~

En el emulador de Android usa `http://10.0.2.2:54321` en un archivo `config/local.android.json`. Para un teléfono USB, conecta el dispositivo, ejecuta `adb reverse tcp:54321 tcp:54321` y usa `http://127.0.0.1:54321`. Luego ejecuta `flutter run -d ID_DEL_DISPOSITIVO --dart-define-from-file=config/local.android.json`. El acceso por HTTP se habilita en la compilación Android de depuración para desarrollo local.

Posible recorrido de prueba: crea el administrador local como se indica arriba, inicia sesión, emite códigos separados de miembro e invitado y canjéalos desde cuentas distintas. Registra un gasto en el bolsillo del invitado y abre el bolsillo del administrador para comprobar que ese gasto es privado.

## Proyecto Supabase alojado

El proyecto `app_alvarez` tiene la referencia `wxmgnnivvuujfhwdpveh`. La app espera la URL y la clave publicable en `config/hosted.json`, un archivo local que Git ignora. Esta configuración sirve para Android y web.

~~~powershell
flutter run -d chrome --dart-define-from-file=config/hosted.json
~~~

La configuración de Flutter usa la clave publicable y la sesión del usuario. Las migraciones de `supabase/migrations` definen los permisos en el servidor. Para revisar qué migraciones se aplicarían antes de desplegar, consulta el encargo en `docs/Raices-prompt.md`.

## Compilar y comprobar

Flutter 3.50.4, Dart 3.14.4 y Node 26.15.1 en Windows. Si Flutter no está en PATH, añade `D:\Herramientas\flutter\bin` a la sesión. Usa el JDK de Android Studio y el SDK de Android indicado por `flutter doctor -v`.

~~~powershell
npm ci
npm test
flutter pub get
flutter analyze
flutter test
flutter build web --no-wasm-dry-run --dart-define-from-file=config/hosted.json
flutter build apk --debug --dart-define-from-file=config/hosted.json
~~~

La web queda en `build/web` y la APK de prueba en `build/app/outputs/flutter-apk/app-debug.apk`. La firma de depuración es para pruebas. En una copia nueva crea `config/hosted.json` a partir de `config/example.json` con la URL y la clave publicable del proyecto. No uses la contraseña de PostgreSQL ni claves de servidor. En CI la APK usa la variable pública `SUPABASE_PUBLISHABLE_KEY` del repositorio si está configurada y los valores de ejemplo en caso contrario.

Regenera [schema.sql](supabase/schema.sql) con `node scripts/schema.mjs` y compruébalo con `node scripts/schema.mjs --check`. Es una concatenación para consulta o base vacía. Si ya hay migraciones aplicadas, usa exclusivamente las pendientes. Antes de desplegar comprueba el destino, la integración automática y el historial con una sesión autorizada de la CLI.

~~~powershell
npx supabase@3.8.0 link --project-ref wxmgnnivvuujfhwdpveh
npx supabase@3.8.0 migration list
npx supabase@3.8.0 db push --dry-run
~~~

Con revisión y autorización del responsable, `npx supabase@3.8.0 db push` aplica las pendientes. Comprueba que la lista local y remota coincidan antes de crear el primer administrador.

## Estado de verificación

| Fase | Resultado |
|---|---|
| 1. Identidad y acceso | Registro, perfil, invitaciones, aprobación, gestión de roles, historial y bolsillo. Pasaron npm ci, npm test con PGlite, flutter pub get, flutter analyze y cuatro pruebas Flutter con HTTP simulado. Faltan Auth y PostgREST locales con Docker, recuperación de contraseña y avatar. |
| 2–6. Economía y colaboración | Pendientes la economía compartida con evidencias, el tablero, eventos, chat, compras, recordatorios, reportes y limpieza. |
| 7. Plataformas | Web compilada. Android SDK 36 detectado. Compilación APK en curso. Faltan prueba física y FCM. |
