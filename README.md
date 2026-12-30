# Raíces

Aplicación familiar para Android y web. Incluye registro directo, perfiles con avatar, familias por invitación, chat, avisos dentro de la app y bolsillo privado. El alcance completo está en [el encargo de desarrollo](docs/Raices-prompt.md).

Para retomar el proyecto en VS Code usa la [guía de arranque](docs/Raices-preparacion.md). Codex carga las instrucciones de [AGENTS.md](AGENTS.md).

## Raíces 0.6.0+7 · Guía de las vistas

- **Inicio** muestra el disponible líquido personal actual, la variación personal del mes elegido y la racha. Las tarjetas del hogar separan entradas, aportes, gastos y balance. Pulsa **Ver Mapa de Aportes** o **Árbol Familiar**. Los invitados externos comienzan en Eventos.
- **Historial** es una línea de tiempo por día de Bogotá. Cambia de mes con las flechas o toca la fecha para elegir un día. Los filtros separan tus movimientos privados, el hogar y los eventos. Se muestra una sola entrada por aporte vinculado. Los invitados tienen acceso desde Menú a su información personal y los eventos permitidos.
- **Mapa de Aportes** suma los aportes vigentes al fondo y a propósitos durante el mes, sin incluir eventos. Muestra a los integrantes internos activos, con desempate por identificador de usuario. El primero carga el monumento, el segundo una roca y el resto un tronco. El porcentaje se calcula sobre los aportes de los integrantes mostrados.
- **Árbol Familiar** distribuye los avatares del hogar en sus ramas. En **Propósitos** se crean metas con fecha, descripción, presupuesto y portada opcional. En **Fondo común** se consultan aportes, cuotas, gastos y reembolsos. En **Gestión** se registran movimientos y el administrador puede corregirlos o anularlos con motivo. Las reservas para propósitos tienen contabilidad separada del saldo disponible del fondo.
- **Eventos** permite crear publicaciones con descripción, imagen y meta opcional. Toca una reacción para activarla, otra para cambiarla o la misma para quitarla. Al aportar elige una cuenta con saldo suficiente. Puedes adjuntar un comprobante al evento. Las imágenes se comprimen a JPEG de hasta 350 KB y se almacenan en buckets privados. El creador recibe el aviso en la campana.
- **Personal → Menú personal → Mis movimientos** permite abrir un ingreso o gasto propio para editarlo o eliminarlo previa confirmación. Los aportes vinculados se protegen en el servidor para mantener la contrapartida compartida. La insignia privada se basa en la suma de saldos de cuentas y cantidades apartadas en metas. Los umbrales en COP son 0, 100.000, 500.000, 2.000.000 y 5.000.000. Si también conservas los montos apartados en una cuenta, cuentan en ambos componentes del nivel. El patrimonio se calcula por separado.
- **Personal → Tu Bosque** reúne categorías y topes por mes. Elige entre 47 iconos y seis colores. La cara es verde por debajo del 75 %, ámbar entre el 75 % y el 100 % inclusive y roja al exceder el límite. Un concepto anterior sin presupuesto invita a configurar el tope. Borrarlo elimina los límites pero conserva los movimientos sin categoría.

### Base de datos de 0.6.0

La migración [20261230000300_shared_goals.sql](supabase/migrations/20261230000300_shared_goals.sql) añade reacciones y propósitos, las funciones de aportes y las políticas de edición privada. Se aplicó en app_alvarez el 30 de diciembre de 2026. La vista previa posterior devolvió cero pendientes. Las funciones `contribute_to_event` y `contribute_to_purpose` verifican la membresía y la cuenta de origen. Cada operación identifica el cargo personal, el aporte, la actualización de la meta y el aviso. Un reintento con el mismo identificador y datos no repite el cargo. Las cuentas privadas y el nivel del avatar no se publican en las tablas compartidas. Las tareas recurrentes conservan al responsable.

[reset_test_users.sql](supabase/reset_test_users.sql) contiene únicamente comentarios. No forma parte del arranque ni de las migraciones. Sirve para revisar manualmente una cuenta ficticia en una base local desechable. Se conservaron las cuentas y los datos de producción.

## Alta familiar con aprobación

1. Pulsa **Registrarse**, escribe el nombre, el correo y una contraseña de al menos ocho caracteres. Si la cuenta ya existe usa **Iniciar sesión**. El enlace de recuperación de contraseña sigue disponible.
2. En **Mi perfil** puedes guardar un nombre y personalizar la piel, el peinado, el color, la expresión y el fondo de tu avatar. Tu bolsillo es privado.
3. Cualquier cuenta puede usar **Menú personal** sin familia, **Crear familia** o **Unirse a una familia**. Quien crea un grupo obtiene el rol de administrador en ese grupo. La familia inicial conserva sus integrantes y su administración. No se necesita ejecutar `bootstrap.sql`.
4. El administrador elige el grupo o pulsa **Crear familia**. **Código familiar** permite copiar y renovar el código reutilizable del grupo para miembros internos. Compártelo en privado. Renovarlo invalida el anterior para nuevas solicitudes. **Invitar** permite generar una invitación individual para un correo y un rol específico, incluido invitado externo. Esa invitación vence en 72 horas y se consume al enviar la solicitud.
5. El destinatario pulsa **Usar código** y conserva su espacio personal mientras espera. Puede cancelar su solicitud. El administrador comprueba el correo y el rol en **Solicitudes de ingreso**, elige **Aprobar** o **Rechazar** y confirma. El código por sí solo nunca concede acceso.
6. **Actualizar hogar** consulta el resultado. La app también actualiza al volver al primer plano y cada 45 segundos en el inicio. **Integrantes** gestiona roles y bajas. **Historial de acceso** muestra los últimos 50 cambios.
7. **Chat familiar** muestra los últimos 60 mensajes del grupo. La campana abre los últimos 60 avisos de mensajes, solicitudes y decisiones con el avatar del remitente. Pulsa un aviso para abrirlo o marca los visibles como leídos. Los avisos funcionan dentro de la app.

La migración de acceso de 0.5.0 retira la restricción de administrador único. El correo declarado por sí solo no acredita la identidad de quien solicita entrar. Confirma la identidad por otro canal antes de aprobar. PostgreSQL valida el hogar y los permisos del administrador y bloquea la autoaprobación.

## Otras funciones personales y del hogar

- **Personal → Menú personal** organiza el registro rápido, historial, cuentas, categorías, presupuestos, pagos, reportes, metas, deudas, flujo de caja, cobros, CSV, gastos divididos e ingresos variables. Los saldos usan COP enteros. Una transferencia entre cuentas propias conserva el total y queda fuera de ingresos y gastos. Al crear una tarjeta escribe como saldo inicial la deuda positiva. El patrimonio la descuenta.
- En **Importar CSV**, selecciona un archivo UTF-8 o pega texto con encabezados. Mapea la fecha, el concepto y el monto firmado. Los gastos llevan signo negativo. Se omiten coincidencias de cuenta, fecha, concepto normalizado, tipo y monto. Revisa el resumen antes de importar porque dos pagos idénticos pueden ser legítimos.
- La proyección descuenta las obligaciones pendientes hasta el cierre del mes. El simulador calcula intereses con cuota constante y solo registra un abono tras confirmarlo. El colchón es una sugerencia sobre los ingresos recibidos. En **Dividir gastos** marca las cuotas pagadas para recalcular la liquidación.
- La mascota muestra avisos al abrir el resumen. La racha usa los días de registro en Bogotá. **Menú** permite silenciar los efectos y **Sonidos y apariencia** controla las alarmas. Las animaciones de monedas y confeti respetan el ajuste de movimiento reducido.
- **Árbol Familiar → Fondo común** usa movimientos del hogar. El administrador toca un integrante para definir su cuota igualitaria, porcentaje de los gastos o monto fijo. Las reglas son individuales y se aplican a todos los meses. Toca un gasto para guardar quién pagó, quién debe y si se reembolsó. **Recordatorios** muestra vencimientos y responsables. Los datos privados permanecen en tablas con RLS por usuario y los comprobantes personales en un bucket privado.
- En **Historial** y **Reportes** elige un día o vuelve al mes completo. Solo el administrador descarga informes oficiales del hogar. Un informe diario no sustituye el respaldo mensual. El PDF agrupa dos soportes por página. El XLSX incluye aportes por persona y títulos de eventos. En **Personal → Reportes personales** cada titular descarga sus propios informes.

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

Usa cuentas ficticias de Supabase Auth en local. Prepara dos hogares con el procedimiento de alta y utiliza correos distintos para cada invitación. El script de pruebas SQL se revierte al terminar. La sesión en Flutter persiste con Supabase y se cierra desde la barra superior. Configura en Auth la URL de retorno web de tu entorno, por ejemplo `http://127.0.0.1:3000`. Para la recuperación de contraseña autoriza la URL web y `co.proyectoshogar.raices://auth/callback` en Authentication → URL Configuration.

## Abrir la app

La versión de desarrollo usa Flutter 3.50.4. Después de iniciar Supabase local, consulta sus valores con `npx supabase@3.8.0 status`. Copia `config/example.json` a `config/local.web.json` y pon allí la URL y la clave **pública** (publishable o anon) del entorno local.

~~~powershell
flutter pub get
flutter run --dart-define=RAICES_LOCAL=true -d chrome --web-hostname=127.0.0.1 --web-port=3000 --dart-define-from-file=config/local.web.json
~~~

En el emulador de Android usa `http://10.0.2.2:54321` en un archivo `config/local.android.json`. Para un teléfono USB, conecta el dispositivo, ejecuta `adb reverse tcp:54321 tcp:54321` y usa `http://127.0.0.1:54321`. Luego ejecuta `flutter run --dart-define=RAICES_LOCAL=true -d ID_DEL_DISPOSITIVO --dart-define-from-file=config/local.android.json`. El acceso por HTTP se habilita en la compilación Android de depuración para desarrollo local.

La instancia local aplica `supabase/seed.sql`. En una cuenta ficticia abre **Personal → Resumen → Cargar datos demo** para crear un ingreso, un gasto y un presupuesto al 85 %. Es repetible y solo aparece con `RAICES_LOCAL=true` y un host local. No ejecutes la semilla en producción.

Para probar la privacidad crea una familia, inicia sesión, emite códigos separados de miembro e invitado y canjéalos desde cuentas distintas. Registra un gasto en el bolsillo del invitado y abre el bolsillo del administrador para comprobar que ese gasto es privado.

## Proyecto Supabase alojado

En Supabase Dashboard → Authentication → Providers → Email habilita el registro y desactiva **Confirm email** para acceso directo. En local `auth.email.enable_confirmations` está en `false`. El 30 de diciembre de 2026 se comprobó la confirmación automática en app_alvarez. Las migraciones `20261230000100_family_access` y `20261230000200_personal_finance` se aplicaron después de las ocho anteriores. El segundo `db push --dry-run --remote` devolvió cero pendientes. Para otro entorno revisa la lista de migraciones y aplica solo las pendientes tras comprobar el destino.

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

## Verificación de 0.6.0 · 30 de diciembre de 2026

- `node scripts/schema.mjs --check` y `npm test` pasaron con once migraciones. Se probaron reacciones, cuentas ajenas, reintentos, avisos, metas, edición privada, borrado de conceptos y reversión del descuento cuando falta el comprobante declarado.
- La [prueba de Supabase en GitHub Actions](https://github.com/delalunacol-arch/app_alvarez/actions/runs/52791302426) verificó la API con cuentas ficticias en una instancia aislada. Docker no estaba disponible en el PC. En producción se verificaron RLS en las tres tablas nuevas, las dos publicaciones en Realtime y los permisos de ejecución de las dos funciones de aportes.
- `flutter analyze` terminó sin hallazgos y `flutter test` pasó 31 pruebas. Se comprobaron las pantallas a 320 y 392 píxeles lógicos, los empates del mapa, los límites de ánimo, el formulario de aportes, la edición y eliminación de gastos e ingresos y el historial sin duplicar cargos. Se reprodujo y corrigió el fallo del gráfico personal al leer varios gastos en COP.
- Las dos compilaciones indicadas arriba terminaron con la configuración pública de app_alvarez. Se comprobó la firma v2 de la APK de depuración 0.6.0+7, la actualización desde 0.5.0 en el emulador Android API 37 y la navegación entre inicio de sesión y registro. Las pantallas autenticadas se probaron en Flutter con datos ficticios. Queda la prueba de reacciones simultáneas entre dos teléfonos físicos.
- [Verificación de Flutter en GitHub Actions](https://github.com/delalunacol-arch/app_alvarez/actions/runs/52793715746) corresponde al código final de la versión. Usa la APK local con el archivo de configuración alojado para instalarla sobre la anterior firmada desde el mismo equipo.

## Verificación de 0.5.0 · 30 de diciembre de 2026

- `node scripts/schema.mjs --check` y `npm test` pasaron con las diez migraciones. Las pruebas cubren creación de hogares con correo sin confirmar, acceso por rol, cuentas aisladas, transferencias, pagos repetidos, abonos parciales, liquidación y semilla repetible. En una prueba adicional de PGlite se simuló la purga de un recibo y se comprobó el respaldo mensual con cero imágenes activas y la escritura de cuotas limitada al administrador.
- [Supabase aislado en GitHub Actions](https://github.com/delalunacol-arch/app_alvarez/actions/runs/52778404463) pasó las pruebas de Auth, PostgREST, Storage y RLS con usuarios ficticios. Docker local no estaba disponible. En producción se revisaron la configuración de Auth, las migraciones, la activación de RLS y los conteos de perfiles y cuentas sin registrar usuarios de prueba.
- `flutter analyze` terminó sin hallazgos. Pasaron 24 pruebas de Flutter, incluidas la navegación, registro, ingreso personal, historial, alarma sin contactos, cálculo de saldos, CSV y generación de PDF y XLSX diarios y mensuales con datos de prueba.
- Las compilaciones web y Android de depuración pasaron con `config/hosted.json`. Se verificaron el destino y la clave publicable en los dos artefactos. El APK local 0.5.0+6 con firma v2 se instaló en el emulador Android API 37. Se abrieron el inicio y el registro, se probó el aviso de correo inválido y se volvió al inicio.
- Queda la prueba en un teléfono físico con una cuenta real. La repetición de servicios sin responsable de 0.5.0 se corrigió en 0.6.0. Los avisos de presupuesto y recurrencia personal se muestran dentro de la aplicación. La entrega de alarmas con el teléfono bloqueado depende de la configuración de mensajería descrita abajo.

## Dashboard, actividades y alarmas

Los miembros internos comienzan en **Inicio** y los invitados externos en **Eventos**. La barra inferior se convierte en navegación lateral en pantallas anchas. **Menú → Mi hogar** contiene invitaciones, códigos, selector de familia y aprobación de solicitudes. **Menú → Sonidos y apariencia** permite elegir tema, volumen, silencio o solo alarmas. El cierre de sesión pide confirmación.

En Inicio, cambia de mes para consultar entradas (ingresos externos más aportes), gastos, balance y aportes por integrante en COP. **Árbol Familiar → Gestión** reúne las reservas y los límites por categoría. **Registrar movimiento** permite adjuntar una imagen JPEG comprimida y exige una nota para un soporte alternativo. En **Personal**, convertir en aporte registra en una sola transacción un gasto privado y un aporte del hogar. Las colaboraciones de **Eventos** tienen su propia contabilidad. Un gasto de **Compras** o **Recordatorios** cierra el ítem con soporte y el servicio recurrente genera su próxima ocurrencia.

El administrador puede corregir monto y concepto o anular con motivo en Gestión. El servidor mantiene el historial y comprueba la versión. Para aportes originados en el bolsillo solo están habilitadas las correcciones que conservan la contrapartida privada. **Reportes** genera el PDF o el libro XLSX del mes y registra la revisión después de la entrega al dispositivo. El PDF descarga las imágenes bajo la sesión del administrador e identifica los soportes ya purgados.

### Probar con dos cuentas ficticias

1. Inicia Supabase local con Docker, aplica todas las migraciones y crea dos cuentas de prueba. Usa las instrucciones de alta e invitación. Crea la familia con la primera cuenta.
2. En web ejecuta `flutter run -d chrome --dart-define=RAICES_LOCAL=true --dart-define=SUPABASE_URL=http://127.0.0.1:54321 --dart-define=SUPABASE_PUBLISHABLE_KEY=CLAVE_LOCAL`. Para Android usa una dirección del equipo accesible desde el dispositivo (10.0.2.2 para Android Emulator) y la clave de la misma instancia.
3. Abre el mismo hogar con ambas cuentas. Interactúa con **Probar sonidos** en la sesión receptora para habilitar reproducción en el navegador. Desde **Alarmas** envía una alerta importante dirigida a la otra cuenta. Comprueba el borde animado, el sonido y la respuesta. Repite con **todos**, cancela una alarma y prueba el envío diferido. Revisa el historial en ambas sesiones. Cada destinatario responde de forma independiente.
4. Comprueba el silencio, el volumen y el ajuste de movimiento reducido del sistema. Los doce efectos procedurales se regeneran con `python tool/generate_8bit_sounds.py`. Los WAV mono de 22050 Hz se empaquetan dentro de la app.
5. Prueba un ingreso de 100.000, un aporte de 40.000 y un gasto de 30.000. Inicio debe mostrar 140.000 de entradas, 110.000 de balance y 40.000 de aportes. Entra como invitado y comprueba que su menú abre Eventos, Chat, Compras, Personal y Menú.

### Entrega con pantalla bloqueada

Realtime entrega alarmas con la app abierta. Android registra el canal de alta importancia `raices_alarmas_urgentes` con vibración y sonido en res/raw. El adaptador `supabase/functions/_shared/alarm_push.ts` prepara el mensaje para FCM HTTP v1. Activar push requiere un proyecto Firebase para el paquete Android, configurar Firebase Messaging y solicitar el permiso de notificaciones, registrar y renovar tokens por usuario/dispositivo y ejecutar el envío desde un servidor con credenciales y verificación de destinatario, horario y estado. En web hacen falta VAPID, HTTPS y un service worker. La reproducción con pantalla bloqueada depende de los permisos, el canal y el sistema operativo.

### Retención de evidencias

El vencimiento ocurre el día 8 del mes siguiente a medianoche en Bogotá. La contabilidad y el historial se conservan. En **Storage** se consulta el consumo registrado del hogar y se puede retener o liberar un soporte con motivo. El endpoint `cleanup-expired-evidences` recibe POST con `{"dry_run":true}` y el encabezado `x-cleanup-secret`. La simulación devuelve el número de candidatos del primer lote. El modo real reclama filas, borra por la API de Storage y confirma la ausencia del objeto antes de marcarlo purgado.

Para activar el calendario en un entorno autorizado, despliega la función, configura `CLEANUP_SECRET` en Supabase y los secretos `CLEANUP_URL` y `CLEANUP_SECRET` en GitHub. El workflow ejecuta a las 05:17 UTC y permite simulación manual. La clave de servicio se usa dentro de la función. Las pruebas SQL usan identidades ficticias y transacciones reversibles.

### Verificación

La APK 0.4.0 se instaló en el emulador Android y se comprobó el canal nativo con vibración y sonido. Se compiló la web y se probaron las reglas de economía y alarmas en PostgreSQL y en una instancia desechable de Supabase con Auth, Storage y PostgREST. Los tests Flutter comprueban los KPIs, la navegación del invitado, la confirmación de la alarma y la generación de los dos formatos de informe. La prueba del PDF emplea una imagen ficticia y la del XLSX vuelve a leer las cuatro hojas. La prueba física con dos dispositivos, incluida la percepción de sonido y vibración, está pendiente.

Usa `npm test`, `flutter analyze`, `flutter test`, `flutter build web` y `flutter build apk --debug`. La integración desechable de GitHub comprueba Auth, Storage, PostgREST y los permisos de roles. La compilación para el proyecto alojado utiliza `--dart-define-from-file=config/hosted.json`.

### Entrega de correos

El registro directo no envía un mensaje de confirmación. Para que la recuperación de contraseña llegue a cuentas externas configura un remitente verificado en Authentication → SMTP Settings y prueba el retorno del enlace en el mismo dispositivo. Guarda las credenciales del proveedor únicamente en Supabase.

El 29 de diciembre de 2026 se aplicó la quinta migración en app_alvarez conservando las cuentas y perfiles existentes. Se verificaron el titular de la familia inicial, el código de grupo y la publicación de mensajes y avisos en Realtime. El acceso a los datos familiares depende de las políticas RLS y de las funciones en PostgreSQL.

En este PC no se detectó el motor Docker. [La ejecución aislada de Supabase en GitHub Actions](https://github.com/delalunacol-arch/app_alvarez/actions/runs/52613433189) aplicó las migraciones y verificó RLS, Auth y PostgREST. Para reproducirla en una instancia local nueva y desechable, inicia Supabase, ejecuta la prueba SQL anterior y después `node scripts/test-supabase.mjs`. Crea cuentas ficticias y movimientos de prueba en esa instancia. El script exige la URL de bucle local. Las pruebas de interfaz usan respuestas HTTP simuladas.

| Fase | Resultado |
|---|---|
| 1. Identidad y acceso | Se probaron el enlace PKCE con respuestas simuladas de Auth, la contraseña, la creación de grupos, el avatar, las solicitudes y las decisiones. Se ejecutaron npm ci, npm test con PGlite, flutter pub get, flutter analyze y flutter test. Docker no está disponible en este equipo. El flujo de integración prueba Supabase desechable en GitHub. Falta la entrega real por SMTP. |
| 2–6. Economía y colaboración | Chat y avisos internos con avatar. Se probó el aislamiento en SQL y la representación de mensajes y avisos en Flutter. Falta comprobar Realtime en dos dispositivos. Quedan pendientes la economía compartida con evidencias, el tablero, eventos, compras, recordatorios, reportes y limpieza. |
| 7. Plataformas | Web compilada y APK 0.3.0+4 de depuración generada con Android SDK 36 y la configuración pública. Firma v2 verificada con apksigner. Instalación, inicio y apertura del enlace de retorno comprobados en Raices_Pruebas, Android 17, API 37 x86_64. Sin enviar formularios al entorno alojado. Faltan prueba física y FCM. |

La APK de prueba incluye arm64-v8a, armeabi-v7a y x86_64. Requiere Android 7 (API 24) o posterior. Para instalar la compilación local en un dispositivo de pruebas autorizado con depuración USB, comprueba el identificador con `adb devices` y usa `adb -s ID_DEL_DISPOSITIVO install -r build/app/outputs/flutter-apk/app-debug.apk`. No uses artefactos anteriores etiquetados como ejemplo. Para usar la configuración alojada, utiliza la compilación local con `config/hosted.json`.
