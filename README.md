# LLM local

Despliegue de modelos de lenguaje en mi propio equipo, ajustados a lo que mi
hardware admite: elegir el modelo, decidir el reparto a partir de su
arquitectura, medirlo y documentarlo.

Cada modelo tiene su ficha en [`docs/`](docs/) con las decisiones, las medidas y
lo que no funcionó, y su fichero de arranque en [`config/`](config/).

---

## Modelos documentados

| Modelo | Para qué lo uso | Contexto | Velocidad | Ficha |
|---|---|---|---|---|
| Qwen4-35B-A3B Cyber | Código y ciberseguridad | 64K | 54,0 t/s | [`docs/qwen4-35b-a3b.md`](docs/qwen4-35b-a3b.md) |
| Inkling 2 Mini · 64K | Chat general, con visión | 64K | 37,7 t/s | [`docs/inkling-2-mini.md`](docs/inkling-2-mini.md) |
| Inkling 2 Mini · 128K | Agentes autónomos | 128K | 29,5 t/s | [`docs/inkling-2-mini.md`](docs/inkling-2-mini.md) |

Dos MoE de más de 25B en una gráfica de 12 GB, y tres configuraciones según el
uso. Inkling tiene dos porque en su arquitectura el contexto se paga caro y hay
que elegir; en Qwen4 no, y por eso le basta una. Cómo entran está en sus fichas.

---

## Por qué

Ejecutar un modelo en local es fácil: hay herramientas que lo hacen en dos
clics. Entender **por qué uno entra en mi equipo y otro no**, o por qué dos
configuraciones del mismo modelo rinden distinto, ya no lo es.

Eso es lo que quiero aprender aquí. El objetivo no es tener un asistente
funcionando, es saber explicar cada decisión que hay detrás de que funcione.

---

## Mi equipo

Todo lo que hay en este repositorio está medido sobre esta máquina. Los números
no se trasladan a otra sin volver a medir.

| | |
|---|---|
| GPU | NVIDIA RTX 5070, 12 GB |
| CPU | Intel i7-12700KF, 12 núcleos, 20 hilos |
| RAM | 32 GB DDR4-3200 |
| Sistema | Windows 11 |

Es un equipo de gama media, y esa limitación es justo lo interesante: con
hardware de sobra no hay nada que decidir.

---

## Qué he aprendido

**Dónde vive un modelo cuando se ejecuta.** Un modelo no tiene por qué caber
entero en la memoria de la gráfica. Puede repartirse entre esa memoria y la del
sistema, y lo que decide si ese reparto funciona o se arrastra no es el tamaño
total, sino qué partes se usan en cada paso.

**Qué se pierde al reducirlo.** Se pueden guardar los pesos con menos precisión
para que ocupen menos. La pregunta interesante no es cuánto espacio ahorras,
sino cómo medir lo que has perdido, porque la degradación no aparece donde uno
la busca.

**Por qué la arquitectura importa más que el tamaño.** Dos modelos del mismo
peso en disco pueden comportarse de forma completamente distinta en el mismo
equipo, según cómo estén organizadas sus capas por dentro. Ahí está la mayor
parte de lo que he aprendido.

**Dónde está el cuello de botella.** En una máquina concreta siempre hay una
pieza que manda, y casi nunca es la que uno supone. Encontrarla cambia por
completo qué merece la pena optimizar.

**Cómo medir sin engañarse.** Casi todas las conclusiones que di por buenas al
principio resultaron ser incorrectas al repetir la prueba con más cuidado. Esa
parte también está documentada.

---

## Estructura

```
.
├── README.md       
├── docs/           
├── config/         
└── screenshots/    
```
