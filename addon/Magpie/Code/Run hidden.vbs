' Runs "Update prices.bat" with no window, for the hourly and sign-in updates,
' so nothing pops up or takes focus while you play. It only starts that file.
Set fso = CreateObject("Scripting.FileSystemObject")
folder = fso.GetParentFolderName(fso.GetParentFolderName(WScript.ScriptFullName))
CreateObject("WScript.Shell").Run "cmd /c """"" & folder & "\Update prices.bat"" task""", 0, False
