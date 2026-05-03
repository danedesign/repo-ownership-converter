param(
    [switch]$SelfTest,
    [string]$Repo
)

Set-StrictMode -Version Latest

function Find-GitExe {
    $candidates = New-Object System.Collections.Generic.List[string]

    $cmd = Get-Command git.exe -ErrorAction SilentlyContinue
    if ($cmd -and $cmd.Source) {
        $candidates.Add($cmd.Source)
    }

    $commonPaths = @(
        "$env:ProgramFiles\Git\cmd\git.exe",
        "$env:ProgramFiles\Git\bin\git.exe",
        "${env:ProgramFiles(x86)}\Git\cmd\git.exe",
        "${env:ProgramFiles(x86)}\Git\bin\git.exe",
        "C:\Program Files\Git\cmd\git.exe",
        "C:\Program Files\Git\bin\git.exe",
        "C:\Program Files (x86)\Git\cmd\git.exe",
        "C:\Program Files (x86)\Git\bin\git.exe",
        "$env:LOCALAPPDATA\Programs\Git\cmd\git.exe",
        "$env:LOCALAPPDATA\Programs\Git\bin\git.exe"
    )

    foreach ($path in $commonPaths) {
        if ($path) {
            $candidates.Add($path)
        }
    }

    foreach ($path in $candidates | Select-Object -Unique) {
        if ($path -and (Test-Path -LiteralPath $path -PathType Leaf)) {
            return (Resolve-Path -LiteralPath $path).Path
        }
    }

    return $null
}

function Convert-ToGitPath {
    param([Parameter(Mandatory = $true)][string]$Path)

    $fullPath = [System.IO.Path]::GetFullPath($Path)
    return $fullPath.Replace('\', '/')
}

function Normalize-SafeDirectoryValue {
    param([string]$Path)

    if ([string]::IsNullOrWhiteSpace($Path)) {
        return ''
    }

    $value = $Path.Trim().Trim('"').Replace('\', '/')
    return $value.TrimEnd('/').ToLowerInvariant()
}

function Resolve-RepositoryRoot {
    param([Parameter(Mandatory = $true)][string]$InputPath)

    if (-not (Test-Path -LiteralPath $InputPath)) {
        throw "Path does not exist: $InputPath"
    }

    $currentPath = (Resolve-Path -LiteralPath $InputPath).Path
    if (Test-Path -LiteralPath $currentPath -PathType Leaf) {
        $currentPath = Split-Path -LiteralPath $currentPath -Parent
    }

    $directory = New-Object System.IO.DirectoryInfo($currentPath)
    while ($directory) {
        $gitMarker = Join-Path -Path $directory.FullName -ChildPath '.git'
        if (Test-Path -LiteralPath $gitMarker) {
            return $directory.FullName
        }

        $directory = $directory.Parent
    }

    return $currentPath
}

function Test-RepositoryPath {
    param([Parameter(Mandatory = $true)][string]$Path)

    try {
        $root = Resolve-RepositoryRoot -InputPath $Path
        $gitMarker = Join-Path -Path $root -ChildPath '.git'
        return [pscustomobject]@{
            IsRepository = (Test-Path -LiteralPath $gitMarker)
            Root = $root
            Message = ''
        }
    }
    catch {
        return [pscustomobject]@{
            IsRepository = $false
            Root = $Path
            Message = $_.Exception.Message
        }
    }
}

function Invoke-Git {
    param(
        [Parameter(Mandatory = $true)][string]$GitExe,
        [Parameter(Mandatory = $true)][string[]]$Arguments
    )

    $output = & $GitExe @Arguments 2>&1
    return [pscustomobject]@{
        ExitCode = $LASTEXITCODE
        Output = ($output | ForEach-Object { $_.ToString() }) -join [Environment]::NewLine
    }
}

function Get-SafeDirectories {
    param([Parameter(Mandatory = $true)][string]$GitExe)

    $result = Invoke-Git -GitExe $GitExe -Arguments @('config', '--global', '--get-all', 'safe.directory')
    if ($result.ExitCode -ne 0 -and $result.ExitCode -ne 1) {
        throw "Unable to read safe.directory values. $($result.Output)"
    }

    if ([string]::IsNullOrWhiteSpace($result.Output)) {
        return @()
    }

    return @($result.Output -split "`r?`n" | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
}

function Add-SafeDirectory {
    param(
        [Parameter(Mandatory = $true)][string]$GitExe,
        [Parameter(Mandatory = $true)][string]$RepoPath
    )

    $repoInfo = Test-RepositoryPath -Path $RepoPath
    if (-not $repoInfo.IsRepository) {
        throw "The selected folder is not a Git repository: $($repoInfo.Root)"
    }

    $gitPath = Convert-ToGitPath -Path $repoInfo.Root
    $normalizedTarget = Normalize-SafeDirectoryValue -Path $gitPath
    $existing = Get-SafeDirectories -GitExe $GitExe

    if (@($existing | Where-Object { (Normalize-SafeDirectoryValue -Path $_) -eq '*' }).Count -gt 0) {
        return [pscustomobject]@{
            Added = $false
            Path = $gitPath
            Message = 'Git is already configured to trust all repositories.'
        }
    }

    if (@($existing | Where-Object { (Normalize-SafeDirectoryValue -Path $_) -eq $normalizedTarget }).Count -gt 0) {
        return [pscustomobject]@{
            Added = $false
            Path = $gitPath
            Message = 'This repository is already trusted.'
        }
    }

    $result = Invoke-Git -GitExe $GitExe -Arguments @('config', '--global', '--add', 'safe.directory', $gitPath)
    if ($result.ExitCode -ne 0) {
        throw "Unable to add safe.directory. $($result.Output)"
    }

    return [pscustomobject]@{
        Added = $true
        Path = $gitPath
        Message = 'Repository trusted successfully.'
    }
}

function Invoke-SelfTest {
    $tempRoot = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath ('repo-safe-tool-' + [Guid]::NewGuid().ToString('N'))
    $repoRoot = Join-Path -Path $tempRoot -ChildPath 'repo'
    $subFolder = Join-Path -Path $repoRoot -ChildPath 'src'

    New-Item -Path $subFolder -ItemType Directory -Force | Out-Null
    New-Item -Path (Join-Path -Path $repoRoot -ChildPath '.git') -ItemType Directory -Force | Out-Null

    try {
        $root = Resolve-RepositoryRoot -InputPath $subFolder
        if ($root -ne $repoRoot) {
            throw "Expected repository root '$repoRoot', got '$root'."
        }

        $gitPath = Convert-ToGitPath -Path $repoRoot
        if ($gitPath.Contains('\')) {
            throw "Expected Git path to use forward slashes, got '$gitPath'."
        }

        $repoInfo = Test-RepositoryPath -Path $subFolder
        if (-not $repoInfo.IsRepository) {
            throw 'Expected repository detection to succeed.'
        }

        $gitExe = Find-GitExe
        if (-not $gitExe) {
            throw 'Git executable was not found.'
        }

        $oldGlobalConfig = $env:GIT_CONFIG_GLOBAL
        $env:GIT_CONFIG_GLOBAL = Join-Path -Path $tempRoot -ChildPath 'test.gitconfig'
        try {
            $addResult = Add-SafeDirectory -GitExe $gitExe -RepoPath $subFolder
            if (-not $addResult.Added) {
                throw 'Expected safe.directory to be added in temporary Git config.'
            }

            $safeDirectories = Get-SafeDirectories -GitExe $gitExe
            $expectedGitPath = Convert-ToGitPath -Path $repoRoot
            if (@($safeDirectories | Where-Object { $_ -eq $expectedGitPath }).Count -ne 1) {
                throw "Expected temporary Git config to contain '$expectedGitPath'."
            }
        }
        finally {
            $env:GIT_CONFIG_GLOBAL = $oldGlobalConfig
        }

        Write-Host "Self test passed. Git found at: $gitExe"
    }
    finally {
        if (Test-Path -LiteralPath $tempRoot) {
            Remove-Item -LiteralPath $tempRoot -Recurse -Force
        }
    }
}

function Start-Gui {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing

    [System.Windows.Forms.Application]::EnableVisualStyles()

    $gitExe = Find-GitExe

    $form = New-Object System.Windows.Forms.Form
    $form.Text = 'Repo Safe Directory Tool'
    $form.StartPosition = 'CenterScreen'
    $form.Size = New-Object System.Drawing.Size(680, 430)
    $form.MinimumSize = New-Object System.Drawing.Size(620, 380)

    $font = New-Object System.Drawing.Font('Segoe UI', 9)
    $titleFont = New-Object System.Drawing.Font('Segoe UI', 13, [System.Drawing.FontStyle]::Bold)
    $monoFont = New-Object System.Drawing.Font('Consolas', 9)
    $form.Font = $font

    $title = New-Object System.Windows.Forms.Label
    $title.Text = 'Trust a Git repository on this Windows user'
    $title.Font = $titleFont
    $title.AutoSize = $true
    $title.Location = New-Object System.Drawing.Point(20, 18)
    $form.Controls.Add($title)

    $subtitle = New-Object System.Windows.Forms.Label
    $subtitle.Text = 'Drop a repo folder here, or browse for it. The tool only adds Git safe.directory for the current user.'
    $subtitle.AutoSize = $true
    $subtitle.Location = New-Object System.Drawing.Point(22, 52)
    $form.Controls.Add($subtitle)

    $pathLabel = New-Object System.Windows.Forms.Label
    $pathLabel.Text = 'Repository folder'
    $pathLabel.AutoSize = $true
    $pathLabel.Location = New-Object System.Drawing.Point(22, 92)
    $form.Controls.Add($pathLabel)

    $pathBox = New-Object System.Windows.Forms.TextBox
    $pathBox.Location = New-Object System.Drawing.Point(24, 116)
    $pathBox.Size = New-Object System.Drawing.Size(505, 24)
    $pathBox.Anchor = [System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left -bor [System.Windows.Forms.AnchorStyles]::Right
    $form.Controls.Add($pathBox)

    $browseButton = New-Object System.Windows.Forms.Button
    $browseButton.Text = 'Browse...'
    $browseButton.Location = New-Object System.Drawing.Point(545, 114)
    $browseButton.Size = New-Object System.Drawing.Size(95, 28)
    $browseButton.Anchor = [System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Right
    $form.Controls.Add($browseButton)

    $dropPanel = New-Object System.Windows.Forms.Panel
    $dropPanel.Location = New-Object System.Drawing.Point(24, 158)
    $dropPanel.Size = New-Object System.Drawing.Size(616, 88)
    $dropPanel.Anchor = [System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left -bor [System.Windows.Forms.AnchorStyles]::Right
    $dropPanel.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $dropPanel.AllowDrop = $true
    $form.Controls.Add($dropPanel)

    $dropText = New-Object System.Windows.Forms.Label
    $dropText.Text = 'Drop repository folder here'
    $dropText.AutoSize = $true
    $dropText.Location = New-Object System.Drawing.Point(210, 32)
    $dropPanel.Controls.Add($dropText)

    $trustButton = New-Object System.Windows.Forms.Button
    $trustButton.Text = 'Trust this repo'
    $trustButton.Location = New-Object System.Drawing.Point(24, 265)
    $trustButton.Size = New-Object System.Drawing.Size(130, 32)
    $form.Controls.Add($trustButton)

    $refreshButton = New-Object System.Windows.Forms.Button
    $refreshButton.Text = 'Refresh list'
    $refreshButton.Location = New-Object System.Drawing.Point(166, 265)
    $refreshButton.Size = New-Object System.Drawing.Size(110, 32)
    $form.Controls.Add($refreshButton)

    $statusLabel = New-Object System.Windows.Forms.Label
    $statusLabel.AutoSize = $false
    $statusLabel.Location = New-Object System.Drawing.Point(292, 268)
    $statusLabel.Size = New-Object System.Drawing.Size(348, 48)
    $statusLabel.Anchor = [System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left -bor [System.Windows.Forms.AnchorStyles]::Right
    $form.Controls.Add($statusLabel)

    $listLabel = New-Object System.Windows.Forms.Label
    $listLabel.Text = 'Current trusted repositories'
    $listLabel.AutoSize = $true
    $listLabel.Location = New-Object System.Drawing.Point(22, 315)
    $form.Controls.Add($listLabel)

    $safeList = New-Object System.Windows.Forms.ListBox
    $safeList.Location = New-Object System.Drawing.Point(24, 338)
    $safeList.Size = New-Object System.Drawing.Size(616, 43)
    $safeList.Anchor = [System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Bottom -bor [System.Windows.Forms.AnchorStyles]::Left -bor [System.Windows.Forms.AnchorStyles]::Right
    $safeList.Font = $monoFont
    $form.Controls.Add($safeList)

    function Set-Status {
        param(
            [string]$Message,
            [System.Drawing.Color]$Color
        )

        $statusLabel.ForeColor = $Color
        $statusLabel.Text = $Message
    }

    function Refresh-SafeList {
        $safeList.Items.Clear()

        if (-not $gitExe) {
            Set-Status -Message 'Git was not found. Install Git for Windows or add git.exe to PATH.' -Color ([System.Drawing.Color]::DarkRed)
            return
        }

        try {
            foreach ($item in Get-SafeDirectories -GitExe $gitExe) {
                [void]$safeList.Items.Add($item)
            }

            if ($safeList.Items.Count -eq 0) {
                [void]$safeList.Items.Add('(none yet)')
            }
        }
        catch {
            Set-Status -Message $_.Exception.Message -Color ([System.Drawing.Color]::DarkRed)
        }
    }

    function Set-SelectedPath {
        param([string]$Path)

        try {
            $repoInfo = Test-RepositoryPath -Path $Path
            $pathBox.Text = $repoInfo.Root

            if ($repoInfo.IsRepository) {
                Set-Status -Message 'Git repository detected. Click "Trust this repo".' -Color ([System.Drawing.Color]::DarkGreen)
            }
            elseif ($repoInfo.Message) {
                Set-Status -Message $repoInfo.Message -Color ([System.Drawing.Color]::DarkRed)
            }
            else {
                Set-Status -Message 'This folder does not look like a Git repository.' -Color ([System.Drawing.Color]::DarkRed)
            }
        }
        catch {
            Set-Status -Message $_.Exception.Message -Color ([System.Drawing.Color]::DarkRed)
        }
    }

    $dragEnter = {
        if ($_.Data.GetDataPresent([System.Windows.Forms.DataFormats]::FileDrop)) {
            $_.Effect = [System.Windows.Forms.DragDropEffects]::Copy
        }
        else {
            $_.Effect = [System.Windows.Forms.DragDropEffects]::None
        }
    }

    $dragDrop = {
        $files = $_.Data.GetData([System.Windows.Forms.DataFormats]::FileDrop)
        if ($files -and $files.Count -gt 0) {
            Set-SelectedPath -Path $files[0]
        }
    }

    $form.AllowDrop = $true
    $form.Add_DragEnter($dragEnter)
    $form.Add_DragDrop($dragDrop)
    $dropPanel.Add_DragEnter($dragEnter)
    $dropPanel.Add_DragDrop($dragDrop)
    $pathBox.AllowDrop = $true
    $pathBox.Add_DragEnter($dragEnter)
    $pathBox.Add_DragDrop($dragDrop)

    $browseButton.Add_Click({
        $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
        $dialog.Description = 'Select a Git repository folder'
        $dialog.ShowNewFolderButton = $false

        if ($pathBox.Text -and (Test-Path -LiteralPath $pathBox.Text -PathType Container)) {
            $dialog.SelectedPath = $pathBox.Text
        }

        if ($dialog.ShowDialog($form) -eq [System.Windows.Forms.DialogResult]::OK) {
            Set-SelectedPath -Path $dialog.SelectedPath
        }
    })

    $refreshButton.Add_Click({
        Refresh-SafeList
    })

    $trustButton.Add_Click({
        if (-not $gitExe) {
            Set-Status -Message 'Git was not found. Install Git for Windows or add git.exe to PATH.' -Color ([System.Drawing.Color]::DarkRed)
            return
        }

        if ([string]::IsNullOrWhiteSpace($pathBox.Text)) {
            Set-Status -Message 'Choose or drop a repository folder first.' -Color ([System.Drawing.Color]::DarkRed)
            return
        }

        try {
            $result = Add-SafeDirectory -GitExe $gitExe -RepoPath $pathBox.Text
            Set-Status -Message "$($result.Message) $($result.Path)" -Color ([System.Drawing.Color]::DarkGreen)
            Refresh-SafeList
        }
        catch {
            Set-Status -Message $_.Exception.Message -Color ([System.Drawing.Color]::DarkRed)
        }
    })

    if ($gitExe) {
        Set-Status -Message "Git found: $gitExe" -Color ([System.Drawing.Color]::DimGray)
    }
    else {
        Set-Status -Message 'Git was not found. Install Git for Windows or add git.exe to PATH.' -Color ([System.Drawing.Color]::DarkRed)
    }

    Refresh-SafeList

    if ($Repo) {
        Set-SelectedPath -Path $Repo
    }

    [void][System.Windows.Forms.Application]::Run($form)
}

if ($SelfTest) {
    Invoke-SelfTest
    exit 0
}

Start-Gui
