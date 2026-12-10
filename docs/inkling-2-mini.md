# Inkling 2 Mini Uncensored

Un MoE de 26,4B en una RTX 5070 de 12 GB, con llama.cpp y Open WebUI. Los
conceptos generales están en el [README](../README.md); aquí van las decisiones
y las medidas de este modelo en concreto.

Acabó en **dos configuraciones** según el uso:

| | Para qué | Contexto | Velocidad | VRAM libre |
|---|---|---|---|---|
| **64K** | Chat general, con visión | 65.536 | 37,7 t/s | 617 MiB |
| **128K** | Agentes autónomos | 131.072 | 29,5 t/s | 1.487 MiB |

La de 128K usa **menos** VRAM que la de 64K. El porqué está más abajo.

---

## El modelo

[AtomicChat/Inkling-2-Mini-Uncensored-GGUF](https://huggingface.co/AtomicChat/Inkling-2-Mini-Uncensored-GGUF),
variante `AD-Q4_K`, 16,53 GB.

Elegido por arquitectura, no por tamaño:

- **26.400 M parámetros totales, 3.400 M activos** por token. 128 expertos por
  capa, se activan 8.
- **MoE con bucle**: 24 capas almacenadas, pero las capas **6-17 se ejecutan
  tres veces por token**. 48 capas aplicadas con el coste en memoria de 24.
- Atención de ventana deslizante (1024 tokens) en 20 capas. **Atención global
  solo en las capas 5, 11, 17 y 23.**

Ese último punto es el que hace posible todo lo demás.

### La cuantización elegida

| | Q4_K | IQ3_S | IQ2_M |
|---|---|---|---|
| Tamaño | 16,53 GB | 13,34 GB | 8,67 GB |
| Divergencia KL vs BF16 | **0,0115** | 0,0235 | 0,132 |
| Acuerdo top-1 | **95,6 %** | 93,8 % | 85,7 % |

Q6_K (24 GB) obliga a mandar demasiados expertos a RAM y el ancho de banda
anula la ganancia de calidad. El IQ3 duplica la divergencia.

### Abliterated vs uncensored

Dos variantes del mismo modelo base:

| | Método |
|---|---|
| `orcarouter/...-abliterated` | Ablación completa en BF16 |
| `AtomicChat/...-Uncensored` | LoRA de rango 1 sobre 49 puntos de escritura del residual stream |

Elegí la segunda: la intervención es más quirúrgica y degrada menos el
razonamiento.

Lo que publica su autor sobre el coste de la edición:

| Métrica | Original | Editado |
|---|---|---|
| MMLU (2.000 preguntas) | 80,65 % | 79,15 % (−1,50, McNemar p = 0,006) |
| **Llamadas a herramienta válidas (20)** | 18 | **20** |
| **Aguja en contexto largo (3)** | 3 | 3 |
| Rechazos en prompts dañinos | 100 % | 0 % |
| XSTest, prompts seguros rechazados (250) | 10 (4,0 %) | **0** |

Las dos filas en negrita son las que importan para uso con agentes, y las dos
mejoran o se mantienen. El autor también publica dos resultados que marca como
fallo propio: la KL del primer token en prompts inofensivos sale 0,94 contra un
umbral de 0,10, y la sonda de fuga 0,11 contra 0,001.

---

## El reparto VRAM / RAM

16,5 GB no caben en 12 GB, así que hay que descargar **solo expertos** con
`-ot`.

La clave específica de este modelo: las capas 6-17 corren tres veces por token,
así que sus expertos se consultan el triple. Interesa dejarlas en VRAM y mandar
a RAM las de los extremos.

```
-ot "blk\.([0-5]|1[89]|2[0-3])\.ffn_.*_exps=CPU"
```

Desglose de la expresión:

| Trozo | Qué hace |
|---|---|
| `blk\.` | Los tensores en GGUF se llaman `blk.N.algo` |
| `([0-5]\|1[89]\|2[0-3])` | Capas 0 a 5, 18, 19 y 20 a 23. Doce en total |
| `\.ffn_.*_exps` | Los tres tensores de pesos de expertos: `gate`, `up` y `down` |
| `=CPU` | Esos tensores se asignan al backend de CPU |

Lo que **no** captura es `ffn_gate_inp`, que es el router. Ese se queda en GPU,
y es correcto: se ejecuta en cada token para decidir qué expertos activan.

Resultado: entre un **20 y un 35 % más rápido** que `-ncmoe 12`, que descarga
doce capas sin saber nada del bucle. En cuanto manda a RAM una capa del bloque
6-17, se pagan tres viajes por token en lugar de uno.

Reparto final: unos 10 GB de pesos en VRAM y unos 6,5 GB en RAM.

---

## Las dos configuraciones

Seis líneas de diferencia:

| Parámetro | 64K | 128K | Por qué |
|---|---|---|---|
| `-c` | `65536` | `131072` | El contexto |
| `-ub` | `128` | `64` | El búfer de cómputo escala con contexto × micro-lote |
| `-ot` | `([0-5]\|1[89]\|2[0-3])` | `([0-6]\|1[7-9]\|2[0-3])` | 12 capas de expertos en CPU frente a 14 |
| `--mmproj` | sí | **no** | ~640 MiB que solo sirven para procesar imágenes |
| `-t` | `16` | `12` | Dejar hilos libres a una VM que corre en paralelo |
| `--alias` | no | `inkling2` | Nombre limpio en la API en vez de la ruta de Windows |

Comunes a las dos, y es lo que define la calidad:

```
-ngl 99                  todas las capas a GPU, el reparto fino lo hace -ot
-fa on                   flash attention
-ctk q8_0 / -ctv q8_0    caché KV a 8 bits, no a 4
reasoning_effort medium
temp 1.0 / top-p 0.95 / top-k 20
```

La caché KV en `q8_0` en las dos es deliberado. Bajarla a `q4_0` habría
liberado memoria de sobra, pero degrada justo la recuperación en contextos
largos, que es lo que se está comprando.

### Cómo se llega a 128K

El búfer de cómputo escala así:

```
2 × 24 cabezas × contexto × micro-batch × 4 bytes
```

Doblar el contexto y partir `-ub` por la mitad deja ese búfer igual. Pero la
caché KV **de las cuatro capas con atención global sí crece linealmente**, y eso
no entra en la fórmula. Por eso el primer intento falló: no por el búfer, sino
por un término que faltaba en la cuenta.

Falló reservando **609,71 MiB**, que resultó ser casi exactamente el tamaño del
`mmproj`, el proyector multimodal de 639 MB que no hace falta si no envías
imágenes. Quitarlo, más mandar dos capas de expertos a RAM, liberó más de lo
que costó doblar el contexto.

### Lo que cuesta

Mismo prompt generado en las dos configuraciones:

| | 64K | 128K |
|---|---|---|
| Tokens generados | 15.170 | 12.950 |
| Tiempo | 402 s | 439 s |
| Media real | 37,74 t/s | 29,48 t/s |
| VRAM en uso | 11.610 MiB | 10.740 MiB |
| VRAM libre | 617 MiB | 1.487 MiB |

Un 22 % menos de velocidad por el doble de contexto y 870 MiB más de margen.

Hay un efecto secundario que no esperaba: **la de 128K va plana**. Su `tg_3s` se
mantiene entre 28,7 y 30,0 durante toda la generación, mientras la de 64K baila
entre 35,5 y 41,4.

Es el enrutado de expertos. En la de 64K, cuando los 8 que tocan están en VRAM
sube a 41 y cuando caen en RAM baja a 35. Con 14 capas en CPU en vez de 12, una
proporción mayor del cálculo acaba en CPU pase lo que pase y la suerte deja de
importar. Pierdes los picos pero ganas previsibilidad, que para un agente
encadenando decenas de llamadas es útil: puedes estimar cuánto va a tardar.

---

## Por qué el binario de Unsloth

Mismo modelo, mismos flags, distinto compilado:

| Build | Generación | Prefill |
|---|---|---|
| llama.cpp oficial b12839 | 35-36 t/s | 578 t/s |
| **Unsloth b12827** | **38-41 t/s** | **708 t/s** |

Un 12 % sin tocar configuración. También desaparece un aviso del tokenizer
sobre los tokens `eos`/`eog`.

**Aviso.** El zip portable de Unsloth incluye `ggml-cuda.dll` pero **no el
runtime de CUDA**. El servidor arranca sin error y corre en CPU a 8,94 t/s. Se
arregla copiando las DLL desde un build oficial:

```powershell
Get-ChildItem C:\llama -Filter "cu*.dll" | Copy-Item -Destination C:\llama-unsloth -Force
```

---

## Benchmark: pelícano en bicicleta

Prompt: `Generate an SVG of a pelican riding a bicycle`

Exige razonamiento espacial, aritmética de coordenadas y conocimiento de ambos
objetos. Y se evalúa de un vistazo.

| Antes de ajustar los parámetros | Después |
|:---:|:---:|
| ![Antes](../screenshots/pelicano-antes.png) | ![Después](../screenshots/pelicano-despues.png) |

**Antes:** sin cuadro de bicicleta, sin manillar ni sillín, el pájaro flota sin
apoyo, las patas no alcanzan los pedales, hay un trazo suelto sin función.

**Después:** cuadro en diamante con sus cinco tramos, ala apoyada en el
manillar, patas sobre los pedales, plumas de cola y escena de fondo.

Los dos parámetros responsables del salto:

1. `-n` de 8192 a **32768**.
2. Esfuerzo de razonamiento **explícito** en lugar del valor por defecto.

**Aviso metodológico:** esta prueba no sirve para comparar configuraciones entre
sí. Los pesos, la cuantización y el muestreo son idénticos en las dos; `-ot`,
`-ub` y `-c` solo cambian dónde se calcula y cuánto cabe, no la distribución de
probabilidades. Cualquier diferencia entre dos salidas es varianza de ejecución,
que en este prompt es enorme.

---

## Esfuerzo de razonamiento

El razonamiento consume del **mismo presupuesto** que la respuesta. Con
`-n 8192`, el esfuerzo `high` se queda sin tokens a mitad de la reflexión y no
emite nada visible.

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

El modelo escala el razonamiento a la dificultad: una llamada a herramienta se
resuelve en 88 tokens aunque el servidor esté en `medium`.

---

## Pruebas y resultados

| Prueba | Resultado |
|---|---|
| Barrido de hilos | Óptimo en `-t 16` sin otras cargas |
| 11 vs 12 capas de expertos en CPU | Dentro del ruido. Elegida 12 por el margen de VRAM |
| `-ncmoe 12` vs `-ot` manual | `-ot` entre 20 y 35 % más rápido |
| Contexto 131072 con `mmproj` | Falla al reservar 609,71 MiB |
| Contexto 131072 sin `mmproj`, 14 capas en CPU | Funciona, 1.487 MiB libres |
| Cuantización Q3 | Calidad peor, velocidad igual |
| Cuantización Q6_K | No cabe sin hundir el rendimiento |
| Caché KV en q8_0 | Mitad de memoria, sin pérdida apreciable |
| ShadowPlay desactivado | VRAM en reposo de 779 a 614 MiB |
| WSL limitado en `.wslconfig` | Deja de competir por la RAM |

---

## Limitaciones encontradas

**VRAM de 12 GB.** La configuración de 64K deja 617 MiB libres, que es poco:
con el navegador acelerado por hardware o un vídeo reproduciéndose te metes en
memoria compartida. La de 128K deja 1.487 MiB y aguanta.

**La memoria compartida de Windows no avisa.** Al pasarte de VRAM no hay error:
derrama a RAM del sistema y todo se ralentiza. Hay que vigilar el contador
*Memoria de GPU compartida* del Administrador de tareas.

**El contexto cuesta velocidad según se llena.** 40 t/s al empezar, 32 t/s a los
20.000 tokens.

**Contención de CPU.** Con `-t 16` y una VM de 4 vCPU en paralelo se ocupan los
20 hilos lógicos y no queda nada para Windows ni el hipervisor: aparecieron
*soft lockups* en la VM. De ahí el `-t 12` de la segunda configuración.

---

## Configuración final

**[`start-inkling-64k.bat`](../main/config/start-inkling-128k.bat)** — chat general

```
Contexto      65.536, caché KV q8_0, flash attention
Offload       12 capas de expertos en CPU (0-5, 18-23)
Micro-batch   128     Hilos 16     mmproj cargado
37,7 t/s  ·  11.610 MiB de VRAM
```

**[`start-inkling-128k.bat`](../config/start-inkling-128k.bat)** — agentes

```
Contexto      131.072, caché KV q8_0, flash attention
Offload       14 capas de expertos en CPU (0-6, 17-23)
Micro-batch   64      Hilos 12     sin mmproj
29,5 t/s  ·  10.740 MiB de VRAM
```

---

## Referencias

- [llama.cpp](https://github.com/ggml-org/llama.cpp) — arquitectura
  `inkling2_loop` desde la build b12600
- [Builds de Unsloth](https://github.com/unslothai/llama.cpp/releases)
- [Open WebUI](https://github.com/open-webui/open-webui)
