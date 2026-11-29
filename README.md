# Inkling 2 Mini Uncensored en una RTX 5070 de 12 GB

Despliegue de un modelo de 26B en una gráfica de 12 GB, con llama.cpp y Open
WebUI. Objetivo: un asistente local uncensored, sin APIs externas y sin que
nada salga de la máquina.

Rendimiento final: **38-41 t/s**, 64K de contexto, 11,4 GB de VRAM.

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

- **26.400 M parámetros totales, 3.400 M activos** por token (MoE, 128 expertos,
  top-8).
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

Q6_K (24 GB) obliga a mandar demasiados expertos a RAM y el ancho de banda
anula la ganancia. Q3 pierde calidad visible sin ganar velocidad, porque el
cuello de botella no es el tamaño en VRAM.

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
que sus expertos se consultan el triple. Esas se quedan en VRAM. A RAM van las
capas 0-5 y 18-23:

```
-ot "blk\.([0-5]|1[89]|2[0-3])\.ffn_.*_exps=CPU"
```

Entre un **20 y un 35 % más rápido** que `-ncmoe 12`, que reparte sin mirar qué
capas descarga.

Reparto resultante: ~10 GB en VRAM, ~14-15 GB en RAM.

---

## Contexto

El búfer de cómputo escala así:

```
2 × 24 cabezas × contexto × micro-batch × 4 bytes
```

Doblar el contexto y partir `-ub` por la mitad deja el búfer igual, pero la
**caché KV de las cuatro capas con atención global sigue creciendo linealmente**
y eso no entra en la fórmula. Por eso 128K falla aunque el cálculo del búfer
cuadre.

Configuración: **65.536 tokens, `-ub 128`, caché KV en `q8_0`** (la reduce a la
mitad, requiere flash attention).

---

## Pruebas realizadas

| Prueba | Resultado |
|---|---|
| Barrido de hilos | Óptimo en `-t 16` |
| 11 vs 12 capas de expertos en CPU | Diferencia dentro del ruido. Elegida 12 por 899 MiB de margen |
| `-ncmoe 12` vs `-ot` manual | `-ot` entre 20 y 35 % más rápido |
| Contexto 131072 | Falla al reservar 609,71 MiB |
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

La velocidad oscila entre 32 y 40 t/s dentro de una misma generación. No es
ruido: es el enrutado de expertos. Según el contenido, los expertos activos
caen en VRAM o en RAM.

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
17.428 tokens · 508 s · 34,33 t/s de media · 20.693 de contexto al acabar
```

---

## Limitaciones del hardware

**VRAM de 12 GB.** 11,4 GB en uso, 899 MiB de margen. Todo lo que no cabe se va
a RAM y cuesta velocidad.

**DDR4-3200, no DDR5.** ~51 GB/s frente a ~96. Cada token enrutado a un experto
en RAM paga ese peaje. **Es el cuello de botella real del montaje.** XMP ya
activo, PCIe a Gen4 x16 sin degradar: no queda nada que rascar.

**La generación está limitada por ancho de banda, no por cómputo.** Durante una
generación: GPU al 45 %, CPU al 81 %. La gráfica espera a que lleguen los pesos.

**El contexto cuesta velocidad según se llena.** 40 t/s al empezar, 32 t/s a los
20.000 tokens. Es la caché KV creciendo en las capas de atención global.

**La memoria compartida de Windows no avisa.** Al pasarte de VRAM no hay error:
derrama a RAM del sistema y todo se ralentiza. Hay que vigilar el contador
*Memoria de GPU compartida* del Administrador de tareas.

---

## Configuración final

Fichero completo en [`config/start-inkling.bat`](config/start-inkling.bat).

```
Modelo        Inkling-2-Mini-Uncensored-AD-Q4_K  (16,53 GB)
Binario       llama.cpp Unsloth b12827
Contexto      65.536, caché KV q8_0, flash attention
Offload       12 capas de expertos en CPU (0-5, 18-23)
Micro-batch   128
Hilos         16
Salida máx.   32.768
Sampling      temp 1.0, top-p 0.95, top-k 20
```

```
38-41 t/s   respuestas cortas
34 t/s      sostenido en generaciones de 17.000 tokens
11,4 GB     de VRAM de 12
```

---

## Referencias

- [llama.cpp](https://github.com/ggml-org/llama.cpp) — arquitectura
  `inkling2_loop` desde la build b12600
- [Builds de Unsloth](https://github.com/unslothai/llama.cpp/releases)
- [Open WebUI](https://github.com/open-webui/open-webui)
