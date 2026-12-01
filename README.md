# Inkling 2 Mini Uncensored en una RTX 5070 de 12 GB

Despliegue de un modelo de 26B en una gráfica de 12 GB, con llama.cpp y Open
WebUI. Objetivo: un asistente local uncensored, sin APIs externas y sin que
nada salga de la máquina.

Acabó en **dos configuraciones** del mismo modelo, según para qué se use:

| | Uso | Contexto | Velocidad | VRAM libre |
|---|---|---|---|---|
| **64K** | Chat general, con visión | 65.536 | 39 t/s | 617 MiB |
| **128K** | Agentes autónomos | 131.072 | 29,5 t/s | 1.487 MiB |

---

## Hardware

| | |
|---|---|
| CPU | Intel i7-12700KF — 12 núcleos, 20 hilos |
| GPU | NVIDIA RTX 5070 — 12 GB |
| RAM | 32 GB DDR4-3200 |
| SO | Windows 11 |

---

## Modelo

[Inkling 2 Mini Uncensored](https://huggingface.co/AtomicChat/Inkling-2-Mini-Uncensored-GGUF),
variante `AD-Q4_K` (16,53 GB).

Elegido por arquitectura, no por tamaño:

- **26.400 M parámetros totales, 3.400 M activos** por token (MoE, 128 expertos
  por capa, top-8).
- **MoE con bucle**: 24 capas almacenadas, pero las capas **6-17 se ejecutan
  tres veces por token**. 48 capas aplicadas con el coste en memoria de 24.
- Atención de ventana deslizante (1024) en 20 capas. Atención global solo en
  las capas 5, 11, 17 y 23.

Un denso de 26B movería 26.000 M de pesos por token. Este mueve 3.400 M, y el
bucle le da profundidad efectiva por encima de su tamaño nominal.

### Por qué Q4_K

| Métrica | Valor |
|---|---|
| Bits por peso | ~4,8 |
| Divergencia KL vs BF16 | 0,0115 |
| Acuerdo en token top-1 | 95,6 % |

### Abliterated vs uncensored

Comparé dos variantes del mismo modelo base:

| | Método |
|---|---|
| `orcarouter/...-abliterated` | Ablación completa en BF16 |
| `AtomicChat/...-Uncensored` | LoRA de rango 1 sobre 49 puntos de escritura del residual stream |

Me quedé con la segunda: la intervención es más quirúrgica y degrada menos el
razonamiento, que es lo que me interesaba conservar.

---

## Reparto VRAM / RAM

16,5 GB no caben en 12 GB. Bajar `-ngl` descarga capas enteras y manda a RAM
también la atención, que se usa en todos los tokens. La alternativa es
descargar **solo expertos** con `-ot`.

Clave específica de este modelo: las capas 6-17 corren tres veces por token, así
que sus expertos se consultan el triple. Esas interesa dejarlas en VRAM.

```
-ot "blk\.([0-5]|1[89]|2[0-3])\.ffn_.*_exps=CPU"
```

Entre un **20 y un 35 % más rápido** que `-ncmoe 12`, que reparte sin mirar qué
capas descarga. Reparto resultante: unos 10 GB de pesos en VRAM y unos 6,5 GB
en RAM del sistema.

---

## Las dos configuraciones

Diferencias, seis líneas:

| Parámetro | 64K | 128K | Por qué |
|---|---|---|---|
| `-c` | `65536` | `131072` | El contexto |
| `-ub` | `128` | `64` | El búfer de cómputo escala con contexto × micro-lote |
| `-ot` | `([0-5]\|1[89]\|2[0-3])` | `([0-6]\|1[7-9]\|2[0-3])` | 12 capas de expertos en CPU frente a 14 |
| `--mmproj` | sí | **no** | ~640 MiB que solo sirven para procesar imágenes |
| `-t` | `16` | `12` | Dejar hilos libres a una VM que corre en paralelo |

Lo que **no** cambia, que es lo que define la calidad:

```
-ngl 99                  todas las capas a GPU, el reparto fino lo hace -ot
-fa on                   flash attention
-ctk q8_0 / -ctv q8_0    caché KV a 8 bits, no a 4
reasoning_effort medium
temp 1.0 / top-p 0.95 / top-k 20
```

La caché KV en `q8_0` en las dos es deliberado. Bajarla a `q4_0` habría
liberado memoria de sobra y hecho el 128K trivial, pero degrada justo la
recuperación en contextos largos, que es lo que se está comprando.

### Cómo se llega a 128K

El búfer de cómputo escala así:

```
2 × 24 cabezas × contexto × micro-batch × 4 bytes
```

Doblar el contexto y partir `-ub` por la mitad deja ese búfer igual. Pero la
caché KV **de las cuatro capas con atención global sí crece linealmente**, y eso
no entra en la fórmula. Por eso el primer intento de 128K falló: no por el
búfer, sino por un término que faltaba en la cuenta.

Falló reservando **609,71 MiB**. Ese número resultó ser casi exactamente el
tamaño del `mmproj`, el proyector multimodal de 639 MB que se carga para
procesar imágenes y que un agente no usa. Quitarlo, más mandar dos capas de
expertos extra a RAM, liberó más de lo que costó doblar el contexto.

Y ahí está la clave arquitectónica: **solo 4 de las 24 capas tienen caché KV que
crece**. Las otras 20 están topadas en su ventana de 1024 tokens y no se enteran
de que has subido el contexto. En un modelo con atención global en las 24 capas,
este salto habría sido imposible.

### Lo que cuesta

Medido generando el mismo prompt en las dos:

| | 64K | 128K |
|---|---|---|
| Tokens generados | 15.170 | 12.950 |
| Tiempo | 402 s | 439 s |
| Media real | 37,74 t/s | 29,48 t/s |
| VRAM en uso | 11.610 MiB | 10.740 MiB |
| VRAM libre | 617 MiB | 1.487 MiB |

Un 22 % menos de velocidad por el doble de contexto y 870 MiB más de margen.

Hay un efecto secundario que no esperaba: **la configuración de 128K va plana**.
Su `tg_3s` se mantiene entre 28,7 y 30,0 durante toda la generación, mientras la
de 64K baila entre 35,5 y 41,4.

La explicación es el enrutado de expertos. En la de 64K, cuando los 8 expertos
que tocan están en VRAM sube a 41 y cuando caen en RAM baja a 35. Con 14 capas
en CPU en vez de 12, una proporción mayor del cálculo acaba en CPU pase lo que
pase, y la suerte del enrutado deja de importar. Pierdes los picos buenos pero
ganas previsibilidad, que para un agente encadenando decenas de llamadas es una
propiedad útil: puedes estimar cuánto va a tardar.

---

## Pruebas realizadas

| Prueba | Resultado |
|---|---|
| Barrido de hilos | Óptimo en `-t 16` sin otras cargas |
| 11 vs 12 capas de expertos en CPU | Diferencia dentro del ruido. Elegida 12 por el margen de VRAM |
| `-ncmoe 12` vs `-ot` manual | `-ot` entre 20 y 35 % más rápido |
| Contexto 131072 con `mmproj` | Falla al reservar 609,71 MiB |
| Contexto 131072 sin `mmproj` y con 14 capas en CPU | Funciona, con 1.487 MiB libres |
| Cuantización Q3 | Calidad peor, velocidad igual |
| Cuantización Q6_K | No cabe sin hundir el rendimiento |
| Caché KV en q8_0 | Mitad de memoria, sin pérdida apreciable |
| ShadowPlay desactivado | VRAM en reposo de 779 a 614 MiB |
| WSL limitado en `.wslconfig` | Deja de competir por la RAM |

### Cómo medir

- El `tg128` de `llama-bench` cae dentro de la zona de calentamiento. No sirve.
- El `tg` acumulado del log del servidor arranca bajo y sube durante más de
  1.000 tokens.
- **El dato válido es `tg_3s`**, la media móvil de 3 segundos.

Y una advertencia sobre comparar calidad entre configuraciones: **no se puede**.
Los pesos, la cuantización y el muestreo son idénticos; `-ot`, `-ub` y `-c` solo
cambian dónde se calcula y cuánto cabe, no la distribución de probabilidades.
Cualquier diferencia que veas entre dos salidas es varianza de ejecución, que en
este prompt es enorme.

---

## Por qué Unsloth

Mismo modelo, mismos flags, distinto compilado:

| Build | Generación | Prefill |
|---|---|---|
| llama.cpp oficial b12839 | 35-36 t/s | 578 t/s |
| **Unsloth b12827** | **38-41 t/s** | **708 t/s** |

Un 12 % sin tocar configuración. También desaparece un aviso del tokenizer sobre
los tokens `eos`/`eog` presente en el build oficial.

**Aviso importante.** El zip portable de Unsloth incluye `ggml-cuda.dll` pero
**no el runtime de CUDA**. El servidor arranca sin error y corre en CPU a
8,94 t/s. Lo delata la columna `backend` de `llama-bench`. Se arregla copiando
las DLL desde un build oficial:

```powershell
Get-ChildItem C:\llama -Filter "cu*.dll" | Copy-Item -Destination C:\llama-unsloth -Force
```

---

## Benchmark: pelícano en bicicleta

Prompt: `Generate an SVG of a pelican riding a bicycle`

Exige razonamiento espacial, aritmética de coordenadas y conocimiento de ambos
objetos. Y se evalúa de un vistazo.

| Antes de aplicar los parámetros | Después de aplicar los parámetros |
|:---:|:---:|
| ![Antes](screenshots/pelicano-antes.png) | ![Después](screenshots/pelicano-despues.png) |

**Antes:** sin cuadro de bicicleta, sin manillar ni sillín, el pájaro flota sin
apoyo, las patas no alcanzan los pedales, hay un trazo suelto sin función.

**Después:** cuadro en diamante con sus cinco tramos, ala apoyada en el
manillar, patas sobre los pedales, plumas de cola y escena de fondo.

Los dos parámetros responsables del salto:

1. `-n` de 8192 a **32768**.
2. Esfuerzo de razonamiento **explícito** en lugar del valor por defecto.

---

## Esfuerzo de razonamiento

El razonamiento consume del **mismo presupuesto** que la respuesta. Con
`-n 8192`, `high` se queda sin tokens a mitad del razonamiento y no emite nada
visible.

| Esfuerzo | Tokens de razonamiento | Tiempo | Calidad |
|---|---|---|---|
| `low` | ~1.600 | segundos | Plana |
| `medium` | 3.400 – 6.700 | 2 – 3 min | Correcta |
| `high` | 11.000 – 17.400 | 5 – 8 min | La mejor |
| `max` | >17.400 | >8 min | Detalle decorativo, sin mejora estructural |

Ejecución medida en `high`:

```
15.428 tokens · 508 s · 37,73 t/s de media
```

El modelo escala el razonamiento a la dificultad: una llamada a herramienta se
resuelve en 88 tokens aunque el servidor esté en `medium`.

---

## Configuración final

Ficheros completos en [`config/`](config/).

**[`start-inkling-64k.bat`](config/start-inkling-64k.bat)** — chat general

```
Contexto      65.536, caché KV q8_0, flash attention
Offload       12 capas de expertos en CPU (0-5, 18-23)
Micro-batch   128     Hilos 16     mmproj cargado
37,7 t/s  ·  11.610 MiB de VRAM
```

**[`start-inkling-128k.bat`](config/start-inkling-128k.bat)** — agentes

```
Contexto      131.072, caché KV q8_0, flash attention
Offload       14 capas de expertos en CPU (0-6, 17-23)
Micro-batch   64      Hilos 12     sin mmproj
29,5 t/s  ·  10.740 MiB de VRAM
```

Comunes a las dos: `Inkling-2-Mini-Uncensored-AD-Q4_K`, llama.cpp Unsloth
b12827, salida máxima 32.768 tokens, temp 1.0, top-p 0.95, top-k 20.

---

## Referencias

- [llama.cpp](https://github.com/ggml-org/llama.cpp) — arquitectura
  `inkling2_loop` desde la build b12600
- [Builds de Unsloth](https://github.com/unslothai/llama.cpp/releases)
- [Open WebUI](https://github.com/open-webui/open-webui)
