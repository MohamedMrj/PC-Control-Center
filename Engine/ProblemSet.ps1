# Everything the Fix problems workers need, in one place.
foreach ($f in 'Common', 'Junk', 'EnvCheck', 'StartupManager', 'StartupSystem', 'Wifi', 'Scripts', 'Problems', 'ProblemCatalog') { . "$PSScriptRoot\$f.ps1" }
