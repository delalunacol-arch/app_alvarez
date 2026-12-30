# Raíces

Base de una aplicación familiar para Android y web. Incluye verificación por correo, perfiles con avatar, familias por invitación, chat, avisos dentro de la app y bolsillo privado. El alcance completo está en [el encargo de desarrollo](docs/Raices-prompt.md).

Para retomar el proyecto en VS Code usa la [guía de arranque](docs/Raices-preparacion.md). Codex carga las instrucciones de [AGENTS.md](AGENTS.md).

## Alta familiar con aprobación

1. Escribe el correo y pulsa **Verificar correo**. Abre el enlace más reciente en el mismo dispositivo. En **Correo verificado** establece una contraseña de al menos ocho caracteres. La app conserva el correo del paso pendiente para reconocer el retorno incluso tras cerrarse. Si ya tienes cuenta usa **Ya tengo contraseña** y **Iniciar sesión**.
2. En **Mi perfil** puedes guardar un nombre y personalizar la piel, el peinado, el color, la expresión y el fondo de tu avatar. Tu bolsillo es privado.
3. Solo el titular confirmado de `raices_private.owner_config` puede crear familias. La familia inicial ya existe en el proyecto alojado. No ejecutes [bootstrap.sql](supabase/bootstrap.sql) en producción. Sirve para cuentas ficticias en pruebas aisladas.
4. El titular elige el grupo o pulsa **Crear familia**. **Código familiar** permite copiar y renovar el código reutilizable del grupo para miembros internos. Compártelo en privado. Renovarlo invalida el anterior para nuevas solicitudes. **Invitar** permite generar una invitación individual para un correo y un rol específico, incluido invitado externo. Esa invitación vence en 72 horas y se consume al enviar la solicitud.
5. El destinatario pulsa **Usar código** y conserva su espacio personal mientras espera. Puede cancelar su solicitud. El administrador comprueba el correo y el rol en **Solicitudes de ingreso**, elige **Aprobar** o **Rechazar** y confirma. El código por sí solo nunca concede acceso.
6. **Actualizar hogar** consulta el resultado. La app también actualiza al volver al primer plano y cada 45 segundos en el inicio. **Integrantes** gestiona roles y bajas. **Historial de acceso** muestra los últimos 50 cambios.
7. **Chat familiar** muestra los últimos 60 mensajes del grupo. La campana abre los últimos 60 avisos de mensajes, solicitudes y decisiones con el avatar del remitente. Pulsa un aviso para abrirlo o marca los visibles como leídos. Los avisos funcionan dentro de la app.

La cuarta migración impide nombrar otro administrador en el proyecto configurado y vincula el correo confirmado al identificador de Auth. La tercera migración reemplaza el canje directo, incluso para clientes anteriores. PostgreSQL comprueba correo confirmado, membresía vigente del administrador, hogar y rol. Impide la autoaprobación y conserva el último administrador. Las membresías activas anteriores se mantienen.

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
flutter run --dart-define=RAICES_LOCAL=true -d chrome --web-hostname=127.0.0.1 --web-port=3000 --dart-define-from-file=config/local.web.json
~~~

En el emulador de Android usa `http://10.0.2.2:54321` en un archivo `config/local.android.json`. Para un teléfono USB, conecta el dispositivo, ejecuta `adb reverse tcp:54321 tcp:54321` y usa `http://127.0.0.1:54321`. Luego ejecuta `flutter run --dart-define=RAICES_LOCAL=true -d ID_DEL_DISPOSITIVO --dart-define-from-file=config/local.android.json`. El acceso por HTTP se habilita en la compilación Android de depuración para desarrollo local.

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

La web queda en `build/web` y la APK de prueba en `build/app/outputs/flutter-apk/app-debug.apk`. La firma de depuración es para pruebas. En una copia nueva crea `config/hosted.json` a partir de `config/example.json` con la URL y la clave publicable del proyecto. No uses la contraseña de PostgreSQL ni claves de servidor. En CI solo se publica la APK cuando la variable de repositorio `SUPABASE_PUBLISHABLE_KEY` contiene una clave publicable. Para desarrollo local se requiere `--dart-define=RAICES_LOCAL=true`.

Regenera [schema.sql](supabase/schema.sql) con `node scripts/schema.mjs` y compruébalo con `node scripts/schema.mjs --check`. Es una concatenación para consulta o base vacía. Si ya hay migraciones aplicadas, usa exclusivamente las pendientes. Antes de desplegar comprueba el destino, la integración automática y el historial con una sesión autorizada de la CLI.

~~~powershell
npx supabase@3.8.0 link --project-ref wxmgnnivvuujfhwdpveh
npx supabase@3.8.0 migration list
npx supabase@3.8.0 db push --dry-run
~~~

Con revisión y autorización del responsable, `npx supabase@3.8.0 db push` aplica las pendientes. Comprueba que la lista local y remota coincidan antes de crear el primer administrador.

## Estado de verificación

Para recuperar el acceso, usa **Ya tengo contraseña → Olvidé mi contraseña** y abre el último enlace en el teléfono que lo solicitó. En Authentication → URL Configuration permite `co.proyectoshogar.raices://auth/callback` para Android y la URL base de la web con barra final si se despliega esa versión.

### Entrega de correos

El [servicio predeterminado de Supabase](https://supabase.com/docs/guides/auth/auth-smtp) limita el envío a los correos del equipo del proyecto. Para abrir el registro a la familia configura un remitente verificado en Authentication → SMTP Settings con las credenciales del proveedor. Guárdalas únicamente en Supabase. Una vez habilitado, puedes usar [la plantilla de acceso](supabase/templates/access.html) para Confirm signup y Magic Link. Incluye el enlace y un código numérico opcional. El proyecto alojado conserva las plantillas estándar porque rechazó su personalización sin SMTP. Prueba el envío, la recepción y el retorno en el mismo dispositivo antes de distribuir.

El 29 de diciembre de 2026 se aplicó la quinta migración en app_alvarez conservando las cuentas y perfiles existentes. Se verificaron el titular de la familia inicial, el código de grupo y la publicación de mensajes y avisos en Realtime. El acceso a los datos familiares depende de las políticas RLS y de las funciones en PostgreSQL.

En este PC no se detectó el motor Docker. [La ejecución aislada de Supabase en GitHub Actions](https://github.com/delalunacol-arch/app_alvarez/actions/runs/52613433189) aplicó las migraciones y verificó RLS, Auth y PostgREST. Para reproducirla en una instancia local nueva y desechable, inicia Supabase, ejecuta la prueba SQL anterior y después `node scripts/test-supabase.mjs`. Crea cuentas ficticias y movimientos de prueba en esa instancia. El script exige la URL de bucle local. Las pruebas de interfaz usan respuestas HTTP simuladas.

| Fase | Resultado |
|---|---|
| 1. Identidad y acceso | Se probaron el enlace PKCE con respuestas simuladas de Auth, la contraseña, la creación de grupos, el avatar, las solicitudes y las decisiones. Se ejecutaron npm ci, npm test con PGlite, flutter pub get, flutter analyze y flutter test. Docker no está disponible en este equipo. El flujo de integración prueba Supabase desechable en GitHub. Falta la entrega real por SMTP. |
| 2–6. Economía y colaboración | Chat y avisos internos con avatar. Se probó el aislamiento en SQL y la representación de mensajes y avisos en Flutter. Falta comprobar Realtime en dos dispositivos. Quedan pendientes la economía compartida con evidencias, el tablero, eventos, compras, recordatorios, reportes y limpieza. |
| 7. Plataformas | Web compilada y APK 0.3.0+4 de depuración generada con Android SDK 36 y la configuración pública. Firma v2 verificada con apksigner. Instalación, inicio y apertura del enlace de retorno comprobados en Raices_Pruebas, Android 17, API 37 x86_64. Sin enviar formularios al entorno alojado. Faltan prueba física y FCM. |

La APK de prueba incluye arm64-v8a, armeabi-v7a y x86_64. Requiere Android 7 (API 24) o posterior. Para instalar la compilación local en un dispositivo de pruebas autorizado con depuración USB, comprueba el identificador con `adb devices` y usa `adb -s ID_DEL_DISPOSITIVO install -r build/app/outputs/flutter-apk/app-debug.apk`. No uses artefactos anteriores etiquetados como ejemplo. Para usar la configuración alojada, utiliza la compilación local con `config/hosted.json`.
