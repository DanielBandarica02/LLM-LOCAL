# LLM local

Proyecto para aprender a ejecutar modelos de lenguaje en mi propio hardware:
cómo se descargan, cómo están construidos por dentro, y por qué uno de 26.000
millones de parámetros cabe en una gráfica de 12 GB y otro de tamaño parecido
no.

No es una guía para copiar y pegar. Es lo que he ido entendiendo midiendo sobre
mi propia máquina, con los números reales que me ha dado.

| | |
|---|---|
| **Fundamentos** | 
| **Modelos probados** | [`docs/`](docs/) |
| **Configuraciones** | [`config/`](config/) |

---

## Mi hardware

Todo lo que hay aquí está medido sobre este equipo. Los números no se
trasladan a otro sin ajustar.

| | | Qué limita |
|---|---|---|
| GPU | NVIDIA RTX 5070, 12 GB | Cuánto modelo cabe en memoria rápida |
| CPU | Intel i7-12700KF, 12 núcleos, 20 hilos | Lo que se calcula fuera de la gráfica |
| RAM | 32 GB DDR4-3200, ~51 GB/s | **El cuello de botella real** |
| SO | Windows 11 | |

La RAM está en negrita a propósito. Tardé en entender que era la pieza que
mandaba.

---

## 1. Un modelo es un fichero, y la pregunta no es si cabe

Un modelo descargado es un fichero de pesos. El mío ocupa 16,53 GB y mi gráfica
tiene 12 GB, así que la pregunta obvia es "no cabe, ¿verdad?".

La pregunta correcta es otra: **qué parte vive en la VRAM y qué parte en la RAM
del sistema**.

```
VRAM   rápida (cientos de GB/s), poca     -> lo que se usa en cada token
RAM    lenta (~51 GB/s), mucha            -> lo que se usa de vez en cuando
```

Un modelo puede estar repartido entre las dos. Lo que decide si eso funciona o
se arrastra es **cuánto hay que leer de la parte lenta en cada token**, y eso
depende de la arquitectura.

---

## 2. Cuantización: cuántos bits por peso

Los modelos se entrenan en 16 bits por peso. Cuantizar es guardarlos con menos.

```
BF16     16 bits    tamaño completo
Q8_0      8 bits    la mitad
Q6_K     ~6,5 bits
Q4_K     ~4,8 bits  <- el que uso
IQ3_S    ~3,4 bits
IQ3_XXS  ~3,1 bits
```

Menos bits significa menos memoria y menos ancho de banda, a cambio de
precisión. Lo que no es obvio es **cómo saber cuánta precisión pierdes**, y hay
dos métricas que lo dicen mejor que la perplejidad:

| Métrica | Qué mide |
|---|---|
| **Divergencia KL vs BF16** | Cuánto se desvía la distribución de probabilidades del original. Por debajo de 0,02 es casi indistinguible |
| **Acuerdo en el token top-1** | De cada 100 tokens, en cuántos elige el mismo que el modelo sin cuantizar |

De mi modelo, comparando dos cuantizaciones del mismo fichero:

```
Q4_K     KLD 0,0115    acuerdo 95,6 %
IQ3_S    KLD 0,0235    acuerdo 93,8 %
```

El IQ3 duplica la divergencia. Eso **no se nota chateando**, porque la
degradación aparece primero en recuerdo factual poco común, formato preciso
(JSON, argumentos de herramientas), aritmética de varios pasos y recuperación
en contexto largo. Por eso la impresión de uso engaña.

---

## 3. Las capas, y por qué no todas cuestan lo mismo

Aquí está la parte que de verdad explica por qué un modelo entra y otro no.

Un modelo es una pila de capas, y cada capa hace dos cosas: **atención** (mirar
los tokens anteriores) y **red feed-forward** (procesar lo que ha mirado).

### La atención decide cuánta memoria come el contexto

Hay tres formas de hacerla, y la diferencia es enorme:

| Tipo | Qué guarda por token | Coste al subir el contexto |
|---|---|---|
| **Global** | Todos los tokens anteriores | Crece en línea recta |
| **Ventana deslizante** | Solo los últimos N (p. ej. 1024) | **Topado**, no crece |
| **Lineal** | Un estado de tamaño fijo | **Constante**, no crece |

Eso que guarda se llama **caché KV**, y es lo que se come la VRAM cuando subes
el contexto.

Mi modelo tiene 24 capas, de las cuales **solo 4 usan atención global**. Las
otras 20 van con ventana deslizante de 1024 tokens. Por eso pude doblar el
contexto de 64K a 128K y costó menos de 1 GB: 20 de 24 capas ni se enteraron.

En un modelo con atención global en todas sus capas, ese mismo salto habría
sido imposible con 12 GB.

### Los expertos deciden cuánto se lee por token

Un modelo **denso** usa todos sus parámetros en cada token. Uno **MoE** (mezcla
de expertos) divide la parte feed-forward de cada capa en muchas redes
pequeñas, y un **router** elige unas pocas para cada token.

```
Mi modelo:  26.400 M totales  ->  3.400 M activos por token
            128 expertos por capa, se activan 8
```

Eso cambia las reglas. La mayor parte del peso está parada casi siempre, así
que **puede vivir en RAM sin hundir la velocidad**. Un denso de 16 GB con el
mismo reparto iría a 8-10 t/s porque tendría que recorrer todos sus pesos en
cada token.

**El MoE no hace que quepa. Hace que no importe tanto que no quepa.**

### La consecuencia práctica

De ahí sale la decisión de reparto. La atención se usa siempre, así que va a
VRAM. Los expertos se usan poco cada uno, así que son candidatos a RAM. En
llama.cpp eso se hace con `-ot`, que trabaja a nivel de tensor, en vez de
`-ngl`, que mueve capas enteras y se lleva la atención por delante.

Los detalles de cómo se escribe esa expresión están en la ficha de cada modelo.

---

## 4. Dónde está el cuello de botella

Dos fases distintas con límites distintos:

| Fase | Qué hace | Limitado por |
|---|---|---|
| **Prefill** | Procesar el prompt | **Cómputo** |
| **Generación** | Escribir la respuesta | **Ancho de banda de memoria** |

Que la generación esté limitada por ancho de banda explica lo que vi en el
Administrador de tareas: **GPU al 45 %, CPU al 81 %**. La gráfica no iba
sobrada, estaba esperando a que llegaran los pesos desde la RAM del sistema.

Y de ahí sale el techo de mi equipo: tengo DDR4-3200 a unos 51 GB/s, no DDR5 a
~90. Cada token que se enruta a un experto que vive en RAM paga ese peaje. El
XMP ya estaba activo y el PCIe va a Gen4 x16 sin degradar, así que no quedaba
nada que rascar.

---

## 5. Cómo medir sin engañarse

Me equivoqué tres veces antes de dar un número por bueno.

**El `tg128` de `llama-bench` no sirve.** 128 tokens caen de lleno en la zona de
calentamiento.

**El `tg` acumulado del log tampoco.** Empieza bajo y sube durante más de 1.000
tokens, así que si lees pronto subestimas.

**El dato válido es `tg_3s`**, la media móvil de tres segundos.

**Y hay que comprobar en qué backend estás corriendo.** Perdí un rato con el
modelo a 8,94 t/s: el binario tenía la librería de CUDA pero no el runtime,
arrancaba sin error y corría en CPU. Lo delata la columna `backend` de
`llama-bench`.

Una cosa más: la velocidad **oscila dentro de una misma generación**, entre 32
y 40 t/s en mi caso. No es ruido de medición, es el enrutado de expertos. Según
el contenido que esté generando, los 8 expertos que toca activar caen en VRAM o
en RAM.

---

## 6. De dónde se descargan

Los modelos cuantizados para llama.cpp están en **Hugging Face** en formato
**GGUF**, un fichero único que lleva pesos y metadatos.

```bash
pip install huggingface_hub
hf download usuario/repositorio nombre-del-fichero.gguf --local-dir C:\models\destino
```

Cómo leer un nombre de fichero:

```
Inkling-2-Mini-Uncensored-AD-Q4_K.gguf
└─ modelo ──┘ └─ variante ─┘ └ quant ┘
```

Y tres cosas que conviene mirar antes de descargar nada:

- **El `mmproj`** es un fichero aparte, el proyector multimodal. Solo hace falta
  si vas a enviar imágenes, y ocupa VRAM.
- **Los `.sha256`**, si el repositorio los publica, para verificar la descarga.
- **Que los metadatos cuadren.** He visto repositorios donde el número de
  parámetros de la barra lateral no coincide con el nombre, o donde un IQ3 pesa
  más que un Q4. No siempre es malicioso, pero es señal de descuido.

---

## 7. Modelos probados

| Modelo | Arquitectura | Estado | Ficha |
|---|---|---|---|
| Inkling 2 Mini Uncensored | MoE 26,4B / 3,4B activos, con bucle | En uso | [`docs/inkling-2-mini.md`](docs/inkling-2-mini.md) |

---

## Estructura del repositorio

```
.
├── README.md       fundamentos y hardware (este documento)
├── docs/           una ficha por modelo, con sus medidas
├── config/         ficheros de arranque de llama-server
└── screenshots/    capturas de las pruebas
```
