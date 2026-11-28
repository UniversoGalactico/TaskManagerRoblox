# Guía rápida de TaskManagerRoblox

[English](../README.md) · [API completa](API.md)

## ¿Para qué sirve?

Imagina que termina una partida, pero un bucle sigue generando enemigos. O que un jugador se desconecta y sus tareas siguen ejecutándose. TaskManager permite agrupar esas tareas, pedirles que se detengan y registrar la limpieza de objetos o conexiones.

## Instalación

1. Descarga [TaskManagerRoblox.lua](https://github.com/UniversoGalactico/TaskManagerRoblox/releases/download/v1.0.0/TaskManagerRoblox.lua).
2. Crea un ModuleScript llamado TaskManagerRoblox en ServerScriptService.
3. Pega el código. No necesitas otras bibliotecas.

Crea un Script aparte y prueba:

```lua
local TaskManager = require(game.ServerScriptService.TaskManagerRoblox)
local grupo = TaskManager.new()

local tarea, motivo = grupo:spawn(function(ctx)
    while not ctx:isCancelled() do
        print("Tarea activa")
        task.wait(0.5)
    end
end)

assert(tarea, motivo)
task.wait(2)
grupo:close()
```

El grupo solicita cancelar todas sus tareas. El bucle termina al comprobar la señal de cancelación.

## Operaciones principales

| Función | Qué hace |
| --- | --- |
| new() | Crea un grupo independiente |
| grupo:spawn(fn) | Inicia una tarea |
| ctx:isCancelled() | Comprueba si debe detenerse |
| ctx:deferCleanup(fn) | Registra una limpieza que se ejecuta al terminar la tarea |
| tarea:cancel() | Solicita cancelar una tarea |
| grupo:cancelAll() | Cancela las tareas actuales sin cerrar el grupo |
| grupo:close() | Cierra el grupo y solicita cancelar sus tareas |
| grupo:getStats().drained | Indica si un grupo cerrado terminó todas sus tareas y limpiezas |

**Importante:** cancelar no mata el hilo ni despierta una espera bloqueada. La tarea debe comprobar la cancelación y regresar. Comprueba los errores de admisión y de registro de limpieza. Si no se pudo registrar una limpieza, libera ese recurso manualmente.

En [ejemplos de juegos](EXAMPLES.md) encontrarás una partida que termina, una sesión por jugador y una habilidad interrumpible, con código listo para adaptar.

## Prueba automática

Descarga [el modelo de Studio](https://github.com/UniversoGalactico/TaskManagerRoblox/releases/download/v1.0.0/TaskManager_Studio_Test.rbxmx), impórtalo en ServerScriptService con Insert from File y pulsa F5. Debe aparecer:

```text
[TaskManager][FINAL] PASS | 9/9 Studio scenarios
```

La prueba no necesita assets adicionales. Consulta [Testing](TESTING.md) para ver la evidencia y las limitaciones. Licencia MIT.
