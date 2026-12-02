Option Explicit
Dim shell, fs, folder, ps, scriptPath
Set shell = CreateObject("WScript.Shell")
Set fs = CreateObject("Scripting.FileSystemObject")
folder = fs.GetParentFolderName(WScript.ScriptFullName)
ps = shell.ExpandEnvironmentStrings("%SystemRoot%") & "\System32\WindowsPowerShell\v1.0\powershell.exe"
scriptPath = folder & "\MediaForge.ps1"
shell.Run """" & ps & """ -NoProfile -STA -WindowStyle Hidden -File """ & scriptPath & """", 0, False
