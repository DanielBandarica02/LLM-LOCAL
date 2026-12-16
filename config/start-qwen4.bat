@echo off
REM ---------------------------------------------------------------------------
REM Qwen4-35B-A3B Cyber en una RTX 5070 de 12 GB
REM ---------------------------------------------------------------------------

"C:\llama-qwen4\llama-server.exe" ^
  -m "C:\models\qwen4\Qwen4-35B-A3B-Cyber-GSQ-RCO-IQ3_XXS-00001-of-00002.gguf" ^
  -ngl 99 ^
  --n-cpu-moe 16 ^
  -fa on ^
  -ctk q8_0 ^
  -ctv q8_0 ^
  -c 65536 ^
  -ub 512 ^
  -t 12 ^
  -n 32768 ^
  --parallel 1 ^
  --cache-ram 4096 ^
  --jinja ^
  --temp 1.0 ^
  --top-p 0.95 ^
  --top-k 20 ^
  --min-p 0 ^
  --alias qwen4 ^
  --api-key X ^
  --host 0.0.0.0 ^
  --port 8080

pause
