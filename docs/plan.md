# Plan por fases: app de análisis de técnica en el gimnasio

Dec 3, 2026 · @pablo

## Resumen

Una app open source para Android e iOS que analiza tu técnica en un ejercicio a partir de video: cuenta repeticiones, puntúa cada una, marca errores concretos y da recomendaciones. Es local-first: todo corre en el celular, y el coach con LLM usa la API key de cada usuario. Son 7 fases (la última solo si hace falta), cada una con un gate que hay que pasar antes de seguir.

- **Primero se valida el análisis, después la app.** La Fase 0 es un script de Python, sin app ni nube. Si las reglas no pasan sus umbrales, no tiene sentido construir el resto.
- **Open source con licencia Apache 2.0 y local-first.** Sin servidor central no guardás datos de nadie ni operás un servicio. Eso baja tu exposición legal y tu costo.
- **Bring your own key para el coach.** Cada usuario pone su propia API key y paga lo que usa. Sin key, la app da recomendaciones armadas a partir de cada error detectado.
- **Flutter para Android e iOS con un solo código.** Google ya publicó un plugin oficial de MediaPipe para Flutter, con el mismo modelo que se usa en Python.
- **Android primero.** Se instala por APK, gratis. Publicar en iOS cuesta US$ 99 al año, así que queda para la Fase 5.
- **Presupuesto de US$ 10 al mes o menos.** Hasta la Fase 2 usás un servidor privado para iterar rápido. Desde la Fase 3 el servidor es opcional.
- **Primera versión usable en el gimnasio: entre 7 y 9 semanas** a ritmo part-time.

## Contexto para Claude Code

Este doc es la fuente de verdad del proyecto. Las decisiones de stack ya están tomadas: implementalas, no las reabras.

**Estado actual (3/12/2026):** Fase 0, sin empezar. El nombre de la app todavía no está definido.

**Reglas de trabajo:**

1. Trabajá solo en la fase actual. No adelantes tareas de fases siguientes.
2. Una fase termina cuando se cumple su gate y Pablo lo confirma.
3. No agregues tecnologías que no estén en este doc sin preguntar antes.
4. Código, nombres, commits y comentarios en inglés. Las explicaciones para Pablo, en español.
5. Comandos de terminal para Git Bash en Windows.
6. Los videos nunca van al repo. Los umbrales de las reglas viven en YAML, nunca en el código.
7. Pablo maneja Python y FastAPI. Dart, Flutter, Terraform y Kubernetes los está aprendiendo: explicá cada paso nuevo de esas herramientas.

**Estructura del repo de la app:**

```
analysis/   Python: pose, ángulos, segmentación de reps, motor de reglas, reportes (Fase 0)
rules/      Reglas por ejercicio en YAML, compartidas por Python y Dart (Fase 0)
eval/       Golden set (labels y keypoints) y scripts de evaluación (Fase 0)
server/     FastAPI + worker + Postgres (Fases 1 y 2); backend de sync (Fase 4)
app/        App Flutter (desde la Fase 1a)
deploy/     Docker Compose, chart de Helm y Terraform (Fase 4)
docs/       Este plan exportado a Markdown
```

**Glosario:**

| Término | Significado en este proyecto |
| --- | --- |
| Gate | Condición medible que cierra una fase |
| Golden set | Reps etiquetadas a mano (labels + keypoints) contra las que se evalúa la detección |
| Local-first | Pose, reglas e historial corren en el celular; el servidor es opcional |
| Bring your own key | Cada usuario carga su propia API key de LLM; la app llama directo al proveedor |
| Spike | Prueba corta (2 o 3 días) para decidir entre dos opciones con datos |
| Paridad | Los intérpretes de reglas en Python y en Dart dan el mismo resultado sobre el golden set |

## Open source, responsabilidad y costos

La licencia ayuda, pero no alcanza sola. Lo que baja el riesgo legal y el costo es no operar un servicio y no guardar datos de nadie. No soy abogado: antes de publicar en las tiendas o de cobrar, consultá con uno.

| Tema | Qué hacemos | Por qué |
| --- | --- | --- |
| Licencia | Apache 2.0 en todo el repo | Sin garantía y con límite de responsabilidad, salvo lo que exija la ley aplicable ([texto](https://www.apache.org/licenses/LICENSE-2.0)) |
| Lesiones | Pantalla de aceptación al abrir la app: es feedback de técnica, no consejo médico; si duele, parar y consultar. Ninguna promesa de “prevenir lesiones” en el README, las releases ni la tienda | La [ley de defensa del consumidor](https://www.argentina.gob.ar/normativa/nacional/638/actualizacion) alcanza también a servicios gratuitos, así que la licencia no te cubre si operás un servicio |
| Datos personales | Video, pose e historial quedan en el celular. El backend opcional lo levanta cada uno | Lo que revele información de salud es dato sensible según la [ley 25.326](https://www.argentina.gob.ar/normativa/nacional/norma-64790/texto) |
| Distribución | Código en GitHub y APK en GitHub Releases. Play Store y App Store, solo después de consultar | No operás un servicio público |
| Costo del coach | Bring your own key: la key se guarda en el almacenamiento seguro del celular (Keystore en Android, Keychain en iOS) y va directo al proveedor, nunca a un servidor tuyo. Sin key, recomendaciones armadas a partir de cada error | Tu costo de inferencia es cero, aunque la app tenga muchos usuarios |
| Datos de la comunidad | Solo keypoints etiquetados y con consentimiento explícito, nunca videos | Permite mejorar las reglas sin manejar videos de terceros |

## Arquitectura

&#91;embedded content: arquitectura · antes y después de la Fase 3\]

En el MVP el video viaja al servidor y se procesa ahí. Desde la Fase 3 todo corre en el celular, como en las apps del mercado: el coach habla directo con el proveedor de LLM usando la key del usuario, y el backend solo existe si alguien quiere sincronizar su historial.

## Stack por capa

Flutter en el celular y Python para investigar y evaluar. Las reglas son archivos YAML que leen tanto Python como Dart, así no hay dos lógicas distintas.

| Capa | Elección | Por qué |
| --- | --- | --- |
| App móvil | Flutter (Dart) | Un solo código para Android e iOS |
| Pose en el celular (Fase 3) | [mediapipe\_vision](https://pub.dev/packages/mediapipe_vision) o ML Kit Pose: lo decide un spike | mediapipe\_vision es oficial de Google y usa el mismo modelo que Python, pero está en 0.x y en Android corre solo en CPU. [ML Kit Pose](https://developers.google.com/ml-kit/vision/pose-detection) sigue en beta, sin SLA |
| Pose en Python (Fases 0 a 2) | MediaPipe Pose Landmarker, modelo full a 15 fps | 33 landmarks con coordenadas 3D |
| Reglas | Archivos YAML declarativos, con un intérprete en Python y otro en Dart | CI verifica que los dos den el mismo resultado sobre el golden set |
| Historial en el celular | SQLite local | Funciona sin conexión y sin servidor |
| Coach | Bring your own key: la app llama directo al proveedor (OpenRouter u otro) y pide JSON con esquema | Cada recomendación cita una rep y un error existentes. Sin key, recomendaciones armadas a partir de cada error |
| Key del usuario | Almacenamiento seguro del sistema (Keystore en Android, Keychain en iOS) | La key nunca pasa por un servidor tuyo |
| Servidor privado (Fases 1 y 2) | FastAPI + worker + Postgres con cola `SKIP LOCKED`, en Docker Compose + Caddy | Para iterar rápido mientras la usás solo vos |
| Backend opcional (Fase 4) | Sync del historial, publicado con Docker Compose y un chart de Helm | Lo levanta quien lo quiera; vos no operás un servicio para todos |
| Archivos | R2 privado para backups y los videos del golden set | R2 tiene [10 GB gratis por mes y egreso sin costo](https://developers.cloudflare.com/r2/pricing/) |
| Licencia | Apache 2.0 | Sin garantía y con límite de responsabilidad |
| Builds de iOS sin Mac | [Codemagic](https://docs.codemagic.io/billing/pricing/) | 500 minutos de macOS gratis por mes |

## Presupuesto mensual

Hasta la Fase 4 se puede mantener entre US$ 0 y 10 al mes. Lo único que rompe el presupuesto es publicar en iOS.

| Componente | Fase 0 (US$) | Fases 1 y 2 (US$) | Fases 3 y 4 (US$) | Nota |
| --- | --- | --- | --- | --- |
| Servidor | 0 | 0 o \~7 a 8,5 | 0 a 8,5 | En las Fases 1 y 2: tu VPS de Vultr si le sobra RAM, una [VM Always Free de Oracle](https://docs.oracle.com/en-us/iaas/Content/FreeTier/resourceref.htm) (2 OCPU, 12 GB) o un [Hetzner CX23](https://docs.hetzner.com/general/infrastructure-and-availability/price-adjustment/) (\~8,5 con 21% de IVA). Desde la Fase 3 la app no lo necesita; solo tu backend de demostración |
| Base de datos | 0 | 0 | 0 | Postgres en el servidor; SQLite en el celular |
| Archivos | 0 | 0 | 0 | R2 es gratis hasta 10 GB |
| LLM | 0 | hasta 1,5 | 0 | En las Fases 1 y 2 usás tu key con un tope de gasto. Desde la Fase 3 cada usuario paga con su propia key |
| Dominio | 0 | 0 | 0 | Un subdominio de pablolerner.dev |
| Builds de la app | 0 | 0 | 0 | Codemagic gratis hasta 500 minutos |
| **Total** | **0** | **0 a 10** | **0 a 8,5** |  |

Pagos fuera de la cuenta mensual y avisos:

- **Google Play: US$ 25, una sola vez.** Una cuenta personal nueva necesita [12 testers durante 14 días](https://support.google.com/googleplay/android-developer/answer/14151465) antes de publicar. El APK por sideload sigue siendo gratis.
- **Apple Developer: US$ 99 al año (unos US$ 8,25 por mes).** Sumado a un servidor pago se pasa de US$ 10. Por eso iOS va en la Fase 5, con el servidor gratis o cuando haya más presupuesto.
- **Ojo con Hetzner:** sus planes baratos [aparecieron sin stock entre septiembre y octubre de 2026](https://www.bitdoze.com/hetzner-cloud-cost-optimized-plans/).
- **Ojo con Oracle:** puede [recuperar una VM Always Free](https://docs.oracle.com/en-us/iaas/Content/FreeTier/freetier_topic-Always_Free_Resources.htm) que en 7 días queda por debajo del 20% de uso, y una app de un solo usuario cumple eso. Sirve para la Fase 4, no para dejar algo prendido meses. Además es ARM: las imágenes van en arm64.

## Fases

La primera versión que usás en el gimnasio sale al final de la Fase 1b, entre 7 y 9 semanas después de arrancar a ritmo part-time. La primera release pública es la de la Fase 3, ya local-first. Ninguna fase empieza sin pasar el gate de la anterior.

### Fase 0 — Validar el análisis en Python (2 a 3 semanas, US$ 0)

Objetivo: saber si con una cámara y reglas simples se detectan errores reales.

1. Repo público en GitHub con licencia Apache 2.0 desde el primer commit. Los videos nunca van al repo.
2. Grabá dos tandas de videos en días distintos: curl de costado (solo el brazo cercano a la cámara) y press de hombros de frente. Incluí errores sutiles, no solo exagerados, y al menos un video vertical del celular.
3. Etiquetá cada rep en un CSV. Los videos crudos van en privado (tu disco o R2 privado).
4. Script: MediaPipe Pose Landmarker (modelo full, 15 fps) → landmarks con el timestamp real de cada frame → ángulos → reps por detección de picos → reglas escritas en YAML, no en código → reporte JSON y video con el esqueleto dibujado (OpenCV).
5. Ajustá los umbrales con la primera tanda y evaluá con la segunda. Medí cuánto tarda un video de 60 s en el servidor real.

**Gate:** conteo exacto en al menos 9 de cada 10 series de la segunda tanda. Una regla queda solo si tiene precision de 0,8 o más y recall de 0,6 o más. Un video de 60 s se procesa en menos de 2 minutos en el servidor.

### Fase 1a — Grabar, subir y ver el reporte (3 a 4 semanas, US$ 0 a 8,5)

Todavía con servidor privado, porque la usás solo vos y así iterás rápido.

1. Backend: FastAPI recibe el video y crea un job en Postgres. Un worker lo toma con `SKIP LOCKED`, corre el código de la Fase 0, guarda el resultado y borra el video, salvo que lo marques para el golden set.
2. La cola tiene heartbeat, un máximo de reintentos y estado `failed`. Un job que se cuelga vuelve a la cola.
3. Deploy: Docker Compose + Caddy con HTTPS. El subdominio de la API va solo con DNS, sin el proxy de Cloudflare: [el plan gratis corta las subidas de más de 100 MB](https://developers.cloudflare.com/support/troubleshooting/http-status-codes/4xx-client-error/error-413).
4. App en Flutter (Android): elegís ejercicio → grabás a 720p, 60 s como máximo → subís → esperás → reporte en tabla con reps, nota por rep y errores. Mensajes claros cuando algo falla, por ejemplo “no se detecta a la persona”.
5. Auth con un token fijo. La instalás por APK.

**Gate:** 10 sesiones reales en 2 semanas, menos de 2 minutos entre subir y ver el reporte, y una lista escrita de las fallas reales.

### Fase 1b — Replay con el esqueleto encima (2 semanas, US$ 0 a 8,5)

1. La API devuelve los keypoints con su timestamp y la app los dibuja sobre el video local.
2. Es la parte más traicionera de la app: rotación, bordes negros y fps variable. Probala con videos verticales y horizontales.

**Gate:** en 5 videos, el esqueleto queda alineado con el cuerpo de principio a fin.

### Fase 2 — Historial y coach (3 semanas, US$ 0 a 10)

1. Historial y gráficos de progreso por ejercicio.
2. Recomendaciones armadas a partir de cada `error_id`, sin LLM. Son el modo por defecto.
3. Coach con LLM usando tu key y un tope de gasto de US$ 1,5. Pide JSON con esquema: cada recomendación cita un `rep_id` y un `error_id` que existen en las métricas, y un validador rechaza las que no. El prompt y el esquema quedan en archivos, para reutilizarlos en el celular.
4. Golden set versionado: labels y keypoints en el repo, con el hash del modelo; los videos crudos en R2 privado. GitHub Actions corre tests y la evaluación en cada PR, y bloquea el merge si la detección empeora.
5. Backup nocturno de Postgres (`pg_dump`) a R2. Un ejercicio más.

**Gate:** evaluación en CI funcionando, ningún rechazo del validador en 20 sesiones y al menos 16 de 20 recomendaciones útiles según vos.

### Fase 3 — Local-first y primera release pública (5 a 7 semanas, US$ 0)

1. Spike de 2 o 3 días: mediapipe\_vision contra ML Kit Pose. Gana el que dé mejor F1 en el golden set.
2. Intérprete de reglas en Dart que lee los mismos YAML. CI corre los dos intérpretes sobre el golden set y exige el mismo resultado.
3. Historial en SQLite dentro del celular. La app funciona sin conexión.
4. Bring your own key: pantalla para cargar la key, guardada en Keystore o Keychain. La app llama directo al proveedor y valida el JSON; sin key, muestra las recomendaciones armadas.
5. Pantalla de aceptación al primer uso: es feedback de técnica, no consejo médico.
6. Primera release pública: APK en GitHub Releases.

**Gate:** en modo avión, la app analiza una serie y muestra el reporte. Python y Dart dan el mismo resultado en todo el golden set, y el F1 del celular no baja más de 0,05 respecto del de Python.

### Fase 4 — Backend opcional e infraestructura como código (4 a 6 semanas, US$ 0 a 8,5)

El producto no lo necesita: es para quien quiera sincronizar su historial entre dispositivos, y para que aprendas el stack.

1. Backend de sync en FastAPI, publicado con Docker Compose y un chart de Helm para que cualquiera lo aloje.
2. Tu instancia de demostración: Terraform crea la VM (o un cluster OKE Basic), el firewall y el DNS. k3s u OKE, con Argo CD sincronizando desde Git.
3. CI: build de imágenes multiarquitectura → GHCR → commit que actualiza el tag → Argo CD despliega.

**Gate:** alguien que no seas vos levanta el backend siguiendo solo el README, con Compose y con Helm. Y vos recreás tu instancia desde cero con Terraform en menos de 1 hora, sin `kubectl apply` a mano.

### Fase 5 — iOS y tiendas (2 semanas, más US$ 99 al año)

1. Consulta con un abogado antes de publicar en cualquier tienda.
2. Build y firma en Codemagic, distribución por TestFlight. Prueba en un iPhone prestado.

**Gate:** la app funciona en un iPhone real igual que en tu Android.

### Fase 6 — Servicio alojado, solo si lo decidís

Con local-first la app no necesita escalar. Esta fase existe solo si algún día querés ofrecer el sync como servicio para otros: primero revisión legal, después más nodos, autoescalado (HPA o KEDA), Prometheus y Grafana.

## Riesgos y preguntas abiertas

El riesgo más grande es técnico, no de infraestructura: que una sola cámara no alcance para detectar los errores que importan. Por eso la Fase 0 va primero.

| Riesgo | Mitigación |
| --- | --- |
| Alguien se lastima usando la app | Licencia Apache 2.0 sin garantía, pantalla de aceptación, ninguna promesa médica, sin servicio público propio y consulta con un abogado antes de las tiendas |
| Con una cámara 2D, algunos errores no se ven desde ciertos ángulos | La app pide un ángulo por ejercicio y solo evalúa los errores visibles desde esa vista; el curl de costado se limita al brazo cercano |
| Reglas que solo funcionan con tus videos exagerados | Umbrales ajustados con una tanda y evaluados con otra, grabada otro día y con errores sutiles |
| Las reglas en Python y en Dart dan resultados distintos | Un solo set de YAML y una prueba de paridad en CI sobre el golden set |
| La key del usuario se filtra | Se guarda en Keystore o Keychain, va directo al proveedor y nunca pasa por un servidor tuyo |
| El servidor tarda demasiado con MediaPipe en CPU compartida | Solo afecta las Fases 1 y 2: modelo full a 15 fps y tiempo medido en el gate de la Fase 0 |
| Subidas cortadas o videos pesados | 720p y 60 s como máximo; la API sin el proxy de Cloudflare |
| El plugin de pose en Flutter es joven (0.x) o el de ML Kit está en beta | Spike de 2 o 3 días en la Fase 3 y decisión según el F1 en el golden set |
| Un worker se cae a mitad de un job | Heartbeat, reintentos con máximo y estado `failed` visible en la app |
| Hetzner sin stock u Oracle que recupera la VM por poco uso | Tener las dos opciones; con Terraform cambiás de proveedor sin rehacer todo |
| Tu gasto en LLM mientras desarrollás | Tope de US$ 1,5 en tu key; desde la Fase 3 cada usuario usa la suya |
| Curva de aprendizaje de Dart y Flutter | La app del MVP tiene 4 pantallas; lo difícil (el análisis) arranca en Python |

Preguntas abiertas:

- ¿Cuánta RAM libre tiene tu VPS de Vultr? Si sobran 2 GB o más, el MVP corre ahí sin costo extra.
- ¿Quién más va a probarla antes de la Fase 5? Define si hace falta pagar Google Play antes.

## Fuentes

- [MediaPipe Pose Landmarker](https://developers.google.com/edge/mediapipe/solutions/vision/pose_landmarker)
- [mediapipe\_vision en pub.dev](https://pub.dev/packages/mediapipe_vision)
- [ML Kit Pose Detection](https://developers.google.com/ml-kit/vision/pose-detection)
- [google\_mlkit\_pose\_detection en pub.dev](https://pub.dev/packages/google_mlkit_pose_detection)
- [Precios de Cloudflare R2](https://developers.cloudflare.com/r2/pricing/)
- [Cloudflare: error 413 por tamaño de subida](https://developers.cloudflare.com/support/troubleshooting/http-status-codes/4xx-client-error/error-413)
- [Precios de Codemagic](https://docs.codemagic.io/billing/pricing/)
- [Oracle: recursos Always Free](https://docs.oracle.com/en-us/iaas/Content/FreeTier/freetier_topic-Always_Free_Resources.htm)
- [Hetzner: precios 2026](https://docs.hetzner.com/general/infrastructure-and-availability/price-adjustment/)
- [Google Play: testers para cuentas personales nuevas](https://support.google.com/googleplay/android-developer/answer/14151465)
- [Apache License 2.0](https://www.apache.org/licenses/LICENSE-2.0)
- [Ley 24.240 de Defensa del Consumidor](https://www.argentina.gob.ar/normativa/nacional/638/actualizacion)
- [Ley 25.326 de Protección de los Datos Personales](https://www.argentina.gob.ar/normativa/nacional/norma-64790/texto)
