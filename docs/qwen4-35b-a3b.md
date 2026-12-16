# Qwen4-35B-A3B Cyber

Un MoE de 35B en la misma RTX 5070 de 12 GB, con llama.cpp y Open WebUI. Los
conceptos generales están en el [README](../README.md); aquí van las decisiones
y las medidas de este modelo en concreto.

Acabó en **una sola configuración**, porque aquí el contexto casi no cuesta:

| | Para qué | Contexto | Velocidad | VRAM libre |
|---|---|---|---|---|
| **64K** | Código, ciberseguridad, uso diario | 65.536 | 54,0 t/s | ~700 MiB |

Casi el doble de velocidad que [Inkling](inkling-2-mini.md) con un modelo más
grande. El porqué está en la arquitectura.

---

## El modelo

[sergiogmn/Qwen4-35B-A3B-Cyber-GGUF](https://huggingface.co/sergiogmn/Qwen4-35B-A3B-Cyber-GGUF),
variante `GSQ-RCO-IQ3_XXS`, 37,3 GB en dos ficheros.

Un fine-tune de ciberseguridad sobre Qwen4-35B-A3B de Alibaba, liberado el 4 de
diciembre de 2026 bajo Apache-2.0.

Elegido por arquitectura, no por tamaño:

- **35.000 M parámetros totales, 3.000 M activos** por token. 256 expertos por
  capa, se activan 8 más 1 compartido.
- **40 capas en 10 bloques de (3 Gated DeltaNet + 1 Qwen Sparse Attention)**.
- Contexto nativo de 1.048.576 tokens.
- Tabla de n-gramas (Per-Layer Embedding) de 10 M de entradas en la capa 2.
- Una cabeza de multi-token prediction incluida en el fichero.

### La atención híbrida, que es lo que importa

| Tipo | Capas | Caché KV |
|---|---|---|
| Gated DeltaNet (atención lineal) | 30 | **Estado fijo, 63 MiB en total** |
| Qwen Sparse Attention | 10 | 25 KiB por token a 16 bits |

Las capas lineales mantienen un estado de tamaño constante: ocupan lo mismo con
mil tokens que con cien mil. Solo 10 de 40 capas tienen caché que crece, y esas
usan atención agrupada con **2 cabezas KV**.

Comparado con Inkling, donde 4 de 24 capas eran de atención global, aquí la
proporción es peor sobre el papel (10 de 40) pero el coste por capa es mucho
menor. El resultado práctico es que a 64K la caché entera son ~800 MB.

### Los dos ficheros

```
00001-of-00002.gguf    14,47 GiB   pesos del modelo
00002-of-00002.gguf    20,27 GiB   tabla de n-gramas (PLE), Q8_0
```

Al servidor se le pasa **solo el primero**; encuentra el segundo por los
metadatos del split. Por eso el log de arranque solo nombra el `00001` y parece
que falta algo.

La tabla de n-gramas no se carga entera en RAM: se mapea en memoria y el
sistema la pagina desde disco según hace falta. Por eso el conjunto funciona en
12 GB de VRAM más 32 de RAM aunque sume 37,3 GB.

---

## El binario importa

Este modelo **no arranca con builds anteriores a la b12969**, que es donde se
incorporó el soporte de Qwen4 el 3 de diciembre de 2026. Las anteriores fallan
con un error que no dice lo que pasa de verdad:

```
unknown pre-tokenizer type: 'qwen4'
```

Aquí se usa la **b13171**, instalada en `C:\llama-qwen4` aparte de la de
Inkling, con el runtime de CUDA 13.5 copiado junto al binario.

```
version: 1.1.1-dev (build 13171, commit 88405c1af)
CUDA0: NVIDIA GeForce RTX 5070 (12199 MiB, 11035 MiB free)
```

---

## El reparto VRAM / RAM

Sin bucle en la arquitectura, todas las capas valen lo mismo, así que no hace
falta la expresión regular de `-ot` que sí necesitaba Inkling. Basta
`--n-cpu-moe N`, que manda a RAM los expertos de N de las 40 capas.

Medido, partiendo de un valor conservador y bajándolo:

| `--n-cpu-moe` | Contexto | VRAM usada | Velocidad | Tokens medidos |
|---|---|---|---|---|
| 24 | 65.536 | 9.048 MiB | 43,4 t/s | 190 |
| 18 | 65.536 | 10.899 MiB | 50,6 t/s | 299 |
| 14 | 32.768 | 11.594 MiB | **61,1 t/s** | 5.685 |
| 15 | 65.536 | 11.835 MiB | 57,5 t/s | 10.557 |
| **16** | 65.536 | ~11.530 MiB | 54,0 t/s | 4.085 |

**Las dos primeras filas subestiman.** Con 190 y 299 tokens la medida sigue en
la zona de calentamiento, donde la media acumulada arrastra el tiempo del
primer token. Solo valen las de miles de tokens.

### Lo que cuesta cada capa

Pasar de 24 a 18 subió la VRAM de 9.048 a 10.899 MiB: **1.851 MiB por 6 capas,
308 MiB por capa.** Con ese número el ajuste deja de ser prueba y error.

### El suelo

A 64K no se puede bajar de unas 15 capas en CPU, y es físico:

```
Pesos no-expertos              ~2,5 GB
Caché KV a 64K                 ~0,8 GB
Búfer de cómputo + escritorio  ~0,7 GB
                               --------
Fijo                           ~4,0 GB
Disponible para expertos       ~8,2 GB de los 13 GB nominales
```

La elección final es **16 en vez de 15**: tres tokens por segundo menos a
cambio de pasar de 392 a unos 700 MiB de VRAM libre. Por debajo de 600 MiB,
abrir el navegador con aceleración por hardware mete al sistema en memoria
compartida de Windows, que no da ningún error y simplemente ralentiza todo.

---

## El contexto sale casi gratis

Consecuencia directa de que solo 10 de 40 capas tengan caché que crece:

| Contexto | Capas en CPU | Velocidad estimada |
|---|---|---|
| 32.768 | ~13 | ~68 t/s |
| 65.536 | ~14 | ~65 t/s |
| 131.072 | ~17 | ~55 t/s |

Recortar a 32K ahorra unos 390 MB, que es una sola capa. No compensa partir el
contexto por la mitad para ganar tres tokens por segundo.

En Inkling el cálculo salía al revés y hubo que mantener dos configuraciones
separadas. Aquí una sola cubre todo.

---

## Benchmark: pelícano en bicicleta

Prompt: `Generate an SVG of a pelican riding a bicycle`

El mismo que se usó con Inkling. Exige razonamiento espacial, aritmética de
coordenadas y conocimiento de ambos objetos. Y se evalúa de un vistazo.

![Pelícano generado por Qwen4 en esfuerzo high](../screenshots/pelicano-qwen4.png)

Cuadro en diamante completo, manillar con puño, ruedas con radios, ala apoyada
en el manillar, patas hasta los pedales, pico con bolsa, líneas de velocidad y
línea de suelo.

**Lo interesante es el tiempo:**

```
4.085 tokens · 1 min 14 s · 54,95 t/s · esfuerzo high
```

Puesto al lado de la misma prueba en Inkling, con el mismo prompt y el mismo
esfuerzo:

| | Tokens | Tiempo | Velocidad |
|---|---|---|---|
| Inkling 2 Mini, high | 17.428 | 8 min 28 s | 34,3 t/s |
| **Qwen4-35B-A3B, high** | **4.085** | **1 min 14 s** | **54,95 t/s** |

Siete veces menos tiempo de espera para un resultado comparable. La velocidad
explica una parte, pero el grueso es que Qwen4 **razona mucho más corto** para
llegar al mismo sitio: 4.085 tokens frente a 17.428.

Eso cambia por completo cómo se siente el modelo en uso real. Inkling en `high`
obliga a irte a hacer otra cosa; este responde mientras esperas.

**Aviso metodológico:** esta prueba no sirve para comparar configuraciones de un
mismo modelo entre sí. Los pesos, la cuantización y el muestreo no cambian con
`--n-cpu-moe`, `-ub` o `-c`: esos parámetros solo deciden dónde se calcula y
cuánto cabe, no la distribución de probabilidades. Cualquier diferencia entre
dos salidas del mismo modelo es varianza de ejecución, que en este prompt es
enorme. Entre modelos distintos sí es orientativa.

---

## Esfuerzo de razonamiento

Al montarlo no se fijó `reasoning_effort` del lado del servidor, a diferencia de
Inkling. El control está en la interfaz, con cinco niveles: Default, Off, Low,
High y Extra High.

El efecto, medido con el mismo prompt:

```
Por defecto    5.685 tokens
High          10.557 tokens
```

A diferencia de Inkling, aquí `-n 32768` sobra de largo: el modelo nunca se
queda sin presupuesto a mitad de la reflexión. Aquel problema desaparece.

Para código conviene `High`. `Extra High` multiplica el tiempo sin arreglar
fallos estructurales.

---

## Lo que el fichero trae y no se está usando

Leyendo la cabecera del GGUF aparecen estos tensores:

```
blk.N.nextn.eh_proj.weight       Q4_K
blk.N.nextn.enorm.weight         F32
blk.N.nextn.hc_head_down.weight  Q4_K
blk.N.nextn.hc_head_norm.weight  F32
blk.N.nextn.hc_head_up.weight    Q4_K
blk.N.nextn.hnorm.weight         F32
```

`nextn` es la cabeza de **multi-token prediction**: una red pequeña entrenada
junto al modelo para proponer el token siguiente barato, que el modelo grande
verifica después. llama.cpp la sabe usar como borrador para decodificación
especulativa con `--spec-type draft-mtp`.

Debería rendir especialmente bien aquí: con 16 capas de expertos en RAM el
cuello es el ancho de banda de la DDR4, y la verificación comprueba varios
tokens en una sola lectura de pesos.

Ganancias publicadas en otras tarjetas:

| Caso | Sin MTP | Con MTP |
|---|---|---|
| RTX 4090 | 158 t/s | 178 t/s |
| RTX 3060 12GB, 40 capas en CPU | 34,5 t/s | 43,2 t/s |
| RTX 5060 Ti, tensor split | 108 t/s | 123 t/s |

Pendiente de activar. Cuesta ~0,3-0,5 GB de búfer extra, así que habrá que
subir `--n-cpu-moe` a 18 para hacerle sitio.

El resto de tensores confirma la arquitectura: `ssm_beta_alpha` son las capas
Gated DeltaNet, `hc_*` las conexiones residuales de cuatro ramas, y
`ffn_down_shexp` el experto compartido.

---

## Pruebas y resultados

| Prueba | Resultado |
|---|---|
| Integridad de los ficheros | 14,47 + 20,27 GiB, coincide con lo publicado |
| Build anterior a la b12969 | Falla con `unknown pre-tokenizer type` |
| `--n-cpu-moe` 24 → 16 | +25 % de velocidad, 2,5 GB más de VRAM usada |
| `--n-cpu-moe` 14 a 64K | Deja ~243 MiB libres, descartado |
| Caché KV en q8_0 | Mitad de memoria, sin pérdida apreciable |
| `-ub 512` frente al 256 de Inkling | Prefill de 428,7 t/s sobre 1.158 tokens |
| Contexto 32K frente a 64K | Solo una capa de diferencia, no compensa |
| Strata con este fichero | Rechazado, ver abajo |

---

## Limitaciones encontradas

**VRAM de 12 GB.** La configuración deja ~700 MiB libres. Es suficiente para
trabajar, pero no para tener a la vez un juego o un vídeo acelerado por
hardware. Si la velocidad cae de golpe sin motivo, es eso.

**IQ3_XXS.** Es una cuantización agresiva, por debajo de los 4 bits por peso.
En el repositorio de origen hay un `Q4_K_M` de 30,6 GB con la tabla PLE a
IQ4_NL que sería **más pequeño y de mejor calidad** que esta combinación:
aquí se está pagando precisión de los expertos para sostener una tabla de
n-gramas a 8 bits que no la necesita. Pendiente de probar.

**Ancho de banda de la RAM.** 16 de 40 capas de expertos viven en DDR4-3200 y
se leen en cada token. Ese es el techo real de la configuración, y no se arregla
con parámetros.

**MTP sin usar.** La cabeza está en el fichero y el soporte está en el binario.
Es la mejora pendiente más clara.

### Lo que no funcionó

**Strata.** Su comando `--inspect` sobre el fichero responde que los expertos sí
usan cuantizaciones que ejecuta (IQ2, IQ3, Q4_K), pero que está *"stored
differently from every file Strata runs"*. Strata no es un motor de propósito
general: solo carga builds preparados de los modelos de su propia lista.

**Subir el contexto sin tocar el reparto.** Subir `-c` sin subir `--n-cpu-moe`
deja la VRAM por debajo de 300 MiB libres y el sistema derrama a memoria
compartida en silencio.

---

## Configuración final

Fichero completo en [`config/start-qwen4.bat`](../config/start-qwen4.bat).

```
Modelo        Qwen4-35B-A3B-Cyber-GSQ-RCO-IQ3_XXS  (14,47 + 20,27 GiB)
Binario       llama.cpp b13171 con runtime CUDA 13.5
Contexto      65.536, caché KV q8_0, flash attention
Offload       16 de 40 capas de expertos en CPU
Micro-batch   512     Hilos 12     Caché de prompt 4 GB
Salida máxima 32.768 tokens
Sampling      temp 1.0, top-p 0.95, top-k 20, min-p 0
54,0 t/s  ·  ~11.530 MiB de VRAM  ·  ~700 MiB libres
```

El micro-batch de 512 es el doble que el de Inkling. Con 30 capas de atención
lineal el búfer de cómputo es barato y el prefill agradece lotes grandes.

---

## Referencias

- [Qwen/Qwen4-35B-A3B](https://huggingface.co/Qwen/Qwen4-35B-A3B) — modelo base
- [sergiogmn/Qwen4-35B-A3B-Cyber-GGUF](https://huggingface.co/sergiogmn/Qwen4-35B-A3B-Cyber-GGUF) — el fine-tune
- [llama.cpp](https://github.com/ggml-org/llama.cpp) — soporte de Qwen4 desde la b12969
