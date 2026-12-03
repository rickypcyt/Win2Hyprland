#Requires AutoHotkey v2.0
#SingleInstance Force
; ============================================================
; Atajos que GlazeWM no puede hacer (multimedia, brillo, capturas).
; Lo arranca GlazeWM (general.startup_commands).
; Win+W y Win+Enter ahora los maneja GlazeWM.
; Tras editar: volver a ejecutar el script (SingleInstance Force lo reemplaza).
;
; Modificadores AHK:  # = Win   ! = Alt   ^ = Ctrl   + = Shift
; ============================================================

; ---------- Workspaces (ALT 1..0) ----------
; Vía rápida: el número se escribe en la named pipe de glaze-bridge.ps1,
; que lo manda a GlazeWM por un WebSocket ya abierto (~1 ms aquí + lo que
; tarde GlazeWM). El puente coalesce las ráfagas (Alt+1234 4321 rápido):
; si GlazeWM está ocupado solo manda la última tecla.
; Si el puente no está disponible, se usa la vía lenta (glazewm.exe, ~270 ms).
global WsTarget := "", WsSent := "", WsBusy := false
GLAZE_CLI := "C:\Program Files\glzr.io\GlazeWM\cli\glazewm.exe"
WS_PIPE := "\\.\pipe\win2hyprland-ws"

; Arrancar el puente. Antes se cierra el que hubiera: si no, un puente viejo
; (de antes de cambiar su código) seguiría corriendo y el nuevo saldría solo.
for proc in ComObjGet("winmgmts:").ExecQuery("SELECT ProcessId, CommandLine FROM Win32_Process WHERE Name='powershell.exe'")
    if InStr(proc.CommandLine, "glaze-bridge.ps1")
        ProcessClose proc.ProcessId
Sleep 300
Run 'powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' A_ScriptDir '\glaze-bridge.ps1"', , "Hide"

; Mantener WSL Arch encendido: Alacritty abre zsh en Arch, y si Arch está apagado
; la primera terminal tarda varios segundos en arrancar la VM.
; Un "sleep infinity" oculto lo mantiene vivo; si ya existe, no se crea otro.
Run 'wsl.exe -d archlinux -u ricky --exec bash -c "pgrep -f ^w2h-keepalive >/dev/null || exec -a w2h-keepalive sleep infinity"', , "Hide"

; ---------- Flow Launcher al arrancar ----------
; Su opción "arrancar con Windows" está desactivada; lo abre este script (que lanza
; GlazeWM al iniciar sesión). Con HideOnStartup arranca oculto. Si ya está abierto
; no se vuelve a lanzar: hacerlo mostraría su buscador.
FLOW_EXE := EnvGet("LOCALAPPDATA") "\FlowLauncher\Flow.Launcher.exe"
if FileExist(FLOW_EXE) && !ProcessExist("Flow.Launcher.exe")
    Run FLOW_EXE

; ---------- Barra al cambiar de pantallas ----------
; Al extender / solo portátil / solo BenQ, Zebar pierde su hueco arriba y las
; ventanas la tapan. WM_DISPLAYCHANGE (0x7E) llega varias veces por cambio, así
; que se espera 3 s desde el último aviso y se reinicia la barra una sola vez.
OnMessage(0x7E, (*) => SetTimer(RestartBar, -3000))
RestartBar() {
    ; Windows PowerShell 5.1: viene con Windows (pwsh 7 no siempre está instalado)
    Run 'powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' A_ScriptDir '\..\scripts\restart-bar.ps1"', , "Hide"
}

; ---------- Ventanas perdidas ----------
; Si GlazeWM se cerró mal, las ventanas de otros workspaces se quedan ocultas
; (abiertas pero invisibles). scripts\uncloak.ps1 las vuelve a mostrar y GlazeWM
; las recoge. Se ejecuta al arrancar (este script lo lanza GlazeWM) y con
; Ctrl+Alt+Shift+U. Windows PowerShell 5.1 a propósito: pwsh 7 no puede.
RecoverWindows() {
    Run 'powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' A_ScriptDir '\..\scripts\uncloak.ps1"', , "Hide"
}
SetTimer RecoverWindows, -3000      ; 3 s tras arrancar, cuando GlazeWM ya gestiona sus ventanas
^!+u::RecoverWindows()


global WsPipe := ""

; Escribe una línea en la pipe del puente. false si el puente no responde.
BridgeSend(line) {
    ; Critical: una pulsación no puede interrumpir a otra, así que los mensajes
    ; llegan al puente en el mismo orden en que se pulsaron.
    Critical
    global WsPipe, WS_PIPE
    msg := line "`n"
    buf := Buffer(StrPut(msg, "UTF-8") - 1)
    StrPut(msg, buf, "UTF-8")
    loop 3 {
        try {
            if !IsObject(WsPipe)
                WsPipe := FileOpen(WS_PIPE, "w")   ; conexión persistente
            if DllCall("WriteFile", "ptr", WsPipe.Handle, "ptr", buf, "uint", buf.Size
                     , "uint*", &written := 0, "ptr", 0)
                return true
        }
        WsPipe := ""                               ; puente reiniciado: reconectar
        Sleep 5
    }
    return false
}

WsGo(name) {
    if !BridgeSend(name)
        WsGoSlow(name)                             ; puente caído: vía lenta
}

; ---------- Win+flechas = swapwindow de Hyprland ----------
; Intercambia la ventana con su vecina del mismo grupo; si no hay, no hace nada
; (el "move" de GlazeWM creaba filas a todo lo ancho). Lo decide glaze-bridge.ps1.
; Win+Shift+flechas siguen en GlazeWM (move = movewindow de Hyprland).
; Win+←/→ = como pulsar dos veces (el puente repite el movimiento si la ventana
; pasó a otra columna; así queda debajo de la ventana destino de un solo toque).
#Left::BridgeSend("swap2 left")
#Right::BridgeSend("swap2 right")
#Up::BridgeSend("swap up")
#Down::BridgeSend("swap down")

WsGoSlow(name) {
    global WsTarget
    WsTarget := name
    SetTimer WsFlush, -1
}

!1::WsGo("1")
!2::WsGo("2")
!3::WsGo("3")
!4::WsGo("4")
!5::WsGo("5")
!6::WsGo("6")
!7::WsGo("7")
!8::WsGo("8")
!9::WsGo("9")
!0::WsGo("10")

WsFlush() {
    global WsTarget, WsSent, WsBusy, GLAZE_CLI
    if WsBusy
        return
    WsBusy := true
    try {
        while (WsTarget != WsSent) {
            t := WsTarget
            RunWait '"' GLAZE_CLI '" command focus --workspace ' t, , "Hide"
            WsSent := t
        }
    }
    WsBusy := false
    ; Si el usuario cambió de workspace por otro medio (clic en la barra),
    ; olvidar el último enviado para no saltarse la próxima pulsación.
    SetTimer () => (WsBusy ? 0 : (WsSent := "")), -400
}

; ---------- Multimedia (CTRL ALT P / N) ----------
^!p::Send "{Media_Play_Pause}"
^!n::Send "{Media_Next}"

; ---------- Brillo (CTRL ALT ] [ ' ;) ----------
^!]::ChangeBrightness(5)
^![::ChangeBrightness(-5)
^!'::ChangeBrightness(5)
^!;::ChangeBrightness(-5)

; ---------- Capturas (CTRL ALT U = región → portapapeles) ----------
^!u::Send "#+s"

; ---------- Luz nocturna (CTRL ALT 0) → ajustes  [DESACTIVADO: quita el "; " para activarlo] ----------
; ^!0::Run "ms-settings:nightlight"

; Brillo de la pantalla del portátil (no funciona en monitores externos).
ChangeBrightness(delta) {
    wmi := ComObjGet("winmgmts:\\.\root\WMI")
    cur := 50
    for m in wmi.ExecQuery("SELECT CurrentBrightness FROM WmiMonitorBrightness WHERE Active=TRUE") {
        cur := m.CurrentBrightness
        break
    }
    new := Max(0, Min(100, cur + delta))
    for m in wmi.ExecQuery("SELECT * FROM WmiMonitorBrightnessMethods WHERE Active=TRUE")
        m.WmiSetBrightness(1, new)
    ToolTip "☀ " new "%"
    SetTimer () => ToolTip(), -900
}

; Atajos solo de este PC (no versionados): si existe ahk\local.ahk, se cargan.
#Include *i %A_ScriptDir%\local.ahk
