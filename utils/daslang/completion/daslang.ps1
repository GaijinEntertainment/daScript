Register-ArgumentCompleter -Native -CommandName daslang, daslang.exe -ScriptBlock {
    param($wordToComplete, $commandAst, $cursorPosition)

    $before = @($commandAst.CommandElements |
        Where-Object { $_.Extent.StartOffset -lt $cursorPosition } |
        ForEach-Object { $_.Extent.Text })
    if ($before -contains '--') { return }
    $prev = if ($wordToComplete) { $before[-2] } else { $before[-1] }

    $options = foreach ($line in (& $before[0] --help 2>$null)) {
        if ($line.TrimEnd("`r") -match '^    (-[^ ,]+)(?:, (-[^ ,]+))?(?: <([^>]*)>)? *(.*)$') {
            [pscustomobject]@{
                Names = @($Matches[1], $Matches[2]) | Where-Object { $_ }
                Value = $Matches[3]
                Help  = if ($Matches[4]) { $Matches[4] } else { $Matches[1] }
            }
        }
    }

    $taking = $options | Where-Object { $_.Value -and $_.Names -contains $prev } | Select-Object -First 1
    if ($taking) {
        if ($taking.Value -like '*|*') {
            $taking.Value -split '\|' | Where-Object { $_ -like "$wordToComplete*" } | ForEach-Object {
                [System.Management.Automation.CompletionResult]::new($_, $_, 'ParameterValue', $_)
            }
        }
        return
    }

    if (-not $wordToComplete) {
        foreach ($option in $options) {
            foreach ($name in $option.Names) {
                [System.Management.Automation.CompletionResult]::new($name, $name, 'ParameterName', $option.Help)
            }
        }
        Get-ChildItem -File -Filter *.das | ForEach-Object {
            [System.Management.Automation.CompletionResult]::new($_.Name, $_.Name, 'ProviderItem', $_.Name)
        }
        return
    }

    if ($wordToComplete -like '-*') {
        foreach ($option in $options) {
            foreach ($name in $option.Names) {
                if ($name -like "$wordToComplete*") {
                    [System.Management.Automation.CompletionResult]::new($name, $name, 'ParameterName', $option.Help)
                }
            }
        }
    }
}
