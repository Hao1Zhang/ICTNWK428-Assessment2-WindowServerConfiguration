# Windows Server Administration Module.
# Provides functions to configure and manage Windows Server 2022 for Mick and Macks Pies.

# Records script activities in a log file on the remote server.
function Write-ActivityLog {
    param(
        $Session, # The remote PowerShell session.
        [string]$Task # The task description.
    )
    $logScript = {
        param([string]$taskDescription)
        $logDirectory = 'C:\myLogs'
        if (-not (Test-Path $logDirectory)) {
            New-Item -Path $logDirectory -ItemType Directory -ErrorAction Stop | Out-Null
        }
        $dateTime = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
        Add-Content -Path "$logDirectory\activity.log" -Value "$dateTime - $taskDescription" -ErrorAction Stop
    }
    # Allow local logging for the localhost disk cleanup task.
    if ($null -eq $Session) {
        & $logScript $Task
    }
    else {
        Invoke-Command -Session $Session -ScriptBlock $logScript -ArgumentList $Task -ErrorAction Stop
    }
}

# Tests the remote server connection and activity logging.
function Test-ServerConnection {
    param(
        [string]$ServerIP # The IP address of the target server.
    )
    $session = $null
    try {
        $cred = Get-Credential -Message 'Enter the Server Administrator credentials'
        $session = New-PSSession -ComputerName $ServerIP -Credential $cred -ErrorAction Stop
        Invoke-Command -Session $session -ScriptBlock {
            Get-ComputerInfo -Property CsDNSHostname
            Get-Date
        } -ErrorAction Stop
        Write-ActivityLog -Session $session -Task 'Testing remote server connection'
        Write-Host 'Remote server connection test completed.' -ForegroundColor Green
    }
    catch { Write-Error "Server connection test failed: $_" }
    finally {
        if ($null -ne $session) { Remove-PSSession -Session $session }
    }
}

# Promotes Windows Server 2022 to a Domain Controller.
function Install-DomainController {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ServerIP # The IP address of the target server.
    )
    $session = $null
    $domainName = 'HZmicksandmacks.local'
    try {
        $cred = Get-Credential -Message 'Enter the Server Administrator credentials'
        $session = New-PSSession -ComputerName $ServerIP -Credential $cred -ErrorAction Stop
        # Validate the target operating system and domain membership.
        Invoke-Command -Session $session -ScriptBlock {
            $os = Get-CimInstance Win32_OperatingSystem
            $computer = Get-CimInstance Win32_ComputerSystem
            if ($os.Caption -notlike '*Windows Server 2022*' -or $computer.PartOfDomain) {
                throw 'Target must be a standalone Windows Server 2022 assessment VM.'
            }
        } -ErrorAction Stop
        $safeModePassword = Read-Host -Prompt 'Enter the DSRM password' -AsSecureString
        Write-ActivityLog -Session $session -Task 'Starting Domain Controller configuration'
        Invoke-Command -Session $session -ScriptBlock {
            if (-not (Get-WindowsFeature -Name AD-Domain-Services).Installed) {
                $result = Install-WindowsFeature -Name AD-Domain-Services -IncludeManagementTools -ErrorAction Stop
                if (-not $result.Success) { throw 'AD DS installation failed.' }
            }
        } -ErrorAction Stop
        Write-ActivityLog -Session $session -Task 'Active Directory Domain Services installed'
        Invoke-Command -Session $session -ScriptBlock {
            param([string]$domain, [SecureString]$password)
            Import-Module ADDSDeployment -ErrorAction Stop
            Install-ADDSForest -DomainName $domain -InstallDNS `
                -SafeModeAdministratorPassword $password -NoRebootOnCompletion:$true -Force -ErrorAction Stop
        } -ArgumentList $domainName, $safeModePassword -ErrorAction Stop
        Write-ActivityLog -Session $session -Task "Domain Controller promotion configured for $domainName"
        Write-Host 'Restart the server to complete the promotion.'
    }
    catch { Write-Error "Domain Controller configuration failed: $_" }
    finally {
        if ($null -ne $session) { Remove-PSSession -Session $session }
    }
}

# Connects to a remote computer within the assessment domain.
function Connect-DomainComputer {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ComputerName # The name of the target domain computer.
    )
    $session = $null
    $domainName = 'HZmicksandmacks.local'
    try {
        $computer = Get-CimInstance Win32_ComputerSystem
        if (-not $computer.PartOfDomain -or $computer.Domain -ne $domainName) {
            throw "The client is not joined to $domainName."
        }
        $cred = Get-Credential -Message 'Enter the Domain Administrator credentials'
        $session = New-PSSession -ComputerName $ComputerName -Credential $cred -ErrorAction Stop
        $remoteDomain = Invoke-Command -Session $session -ScriptBlock {
            (Get-CimInstance Win32_ComputerSystem).Domain
        } -ErrorAction Stop
        if ($remoteDomain -ne $domainName) { throw 'Target is outside the assessment domain.' }
        Write-ActivityLog -Session $session -Task "Remote connection established to $ComputerName"
        # Return the session so the caller can enter it interactively.
        $session
    }
    catch {
        if ($null -ne $session) { Remove-PSSession -Session $session }
        Write-Error "Remote connection failed: $_"
    }
}

# Creates Organizational Units from a CSV file.
function New-DomainOU {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ServerIP, # The address or hostname of the Domain Controller.
        [Parameter(Mandatory = $true)]
        [string]$CsvPath # The path to the CSV file.
    )
    $session = $null
    try {
        if (-not (Test-Path $CsvPath)) { throw 'CSV file does not exist.' }
        $users = Import-Csv -Path $CsvPath -ErrorAction Stop
        $ouNames = $users | Select-Object -ExpandProperty OU -Unique
        $cred = Get-Credential -Message 'Enter the Domain Administrator credentials'
        $session = New-PSSession -ComputerName $ServerIP -Credential $cred -ErrorAction Stop
        foreach ($ouName in $ouNames) {
            if ([string]::IsNullOrWhiteSpace($ouName)) { throw 'OU name is missing.' }
            Write-ActivityLog -Session $session -Task "Checking Organizational Unit: $ouName"
            Invoke-Command -Session $session -ScriptBlock {
                param([string]$name)
                Import-Module ActiveDirectory -ErrorAction Stop
                $domainPath = 'DC=HZmicksandmacks,DC=local'
                if ((Get-ADDomain).DistinguishedName -ne $domainPath) { throw 'Wrong domain.' }
                $ouPath = "OU=$name,$domainPath"
                $existingOU = Get-ADOrganizationalUnit -Filter { DistinguishedName -eq $ouPath } -ErrorAction Stop
                if (-not $existingOU) {
                    New-ADOrganizationalUnit -Name $name -Path $domainPath -Description "$name Department" `
                        -ProtectedFromAccidentalDeletion $true -ErrorAction Stop
                    Write-Host "OU $name created successfully."
                }
                else { Write-Host "OU $name already exists." }
            } -ArgumentList $ouName -ErrorAction Stop
        }
        Write-ActivityLog -Session $session -Task 'Organizational Unit processing completed'
    }
    catch { Write-Error "OU creation failed: $_" }
    finally {
        if ($null -ne $session) { Remove-PSSession -Session $session }
    }
}

# Creates Active Directory users from a CSV file.
function Import-DomainUsers {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ServerIP, # The address or hostname of the Domain Controller.
        [Parameter(Mandatory = $true)]
        [string]$CsvPath # The path to the CSV file.
    )
    $session = $null
    try {
        if (-not (Test-Path $CsvPath)) { throw 'CSV file does not exist.' }
        $users = Import-Csv -Path $CsvPath -ErrorAction Stop
        $cred = Get-Credential -Message 'Enter the Domain Administrator credentials'
        $password = Read-Host -Prompt 'Enter the initial user password' -AsSecureString
        $session = New-PSSession -ComputerName $ServerIP -Credential $cred -ErrorAction Stop
        foreach ($user in $users) {
            $firstName = $user.FirstName
            $lastName = $user.LastName
            $ouName = $user.OU
            $username = "$firstName$lastName".ToLower()
            Write-ActivityLog -Session $session -Task "Processing AD user: $username"
            Invoke-Command -Session $session -ScriptBlock {
                param([string]$firstName, [string]$lastName, [string]$username,
                    [string]$ouName, [SecureString]$password)
                Import-Module ActiveDirectory -ErrorAction Stop
                $domainName = 'HZmicksandmacks.local'
                $domainPath = 'DC=HZmicksandmacks,DC=local'
                if ((Get-ADDomain).DistinguishedName -ne $domainPath) { throw 'Wrong domain.' }
                $ouPath = "OU=$ouName,$domainPath"
                $existingUser = Get-ADUser -Filter { SamAccountName -eq $username } -ErrorAction Stop
                if ($existingUser) { Write-Host "User $username already exists." }
                else {
                    $existingOU = Get-ADOrganizationalUnit -Filter { DistinguishedName -eq $ouPath } -ErrorAction Stop
                    if (-not $existingOU) { throw "Organizational Unit $ouName does not exist." }
                    New-ADUser -Name "$firstName $lastName" -GivenName $firstName -Surname $lastName `
                        -SamAccountName $username -UserPrincipalName "$username@$domainName" -Path $ouPath `
                        -AccountPassword $password -Enabled $true -ChangePasswordAtLogon $true -ErrorAction Stop
                    Write-Host "User $username created successfully."
                }
            } -ArgumentList $firstName, $lastName, $username, $ouName, $password -ErrorAction Stop
        }
        Write-ActivityLog -Session $session -Task 'Active Directory user processing completed'
    }
    catch { Write-Error "User creation failed: $_" }
    finally {
        if ($null -ne $session) { Remove-PSSession -Session $session }
    }
}

# Joins a remote computer to the Active Directory domain.
function Join-DomainComputer {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ServerIP, # The IP address of the Domain Controller.
        [Parameter(Mandatory = $true)]
        [string]$ComputerIP # The IP address of the target computer.
    )
    $session = $null
    $domainName = 'HZmicksandmacks.local'
    try {
        $domainCred = Get-Credential -Message 'Enter the Domain Administrator credentials'
        $localCred = Get-Credential -Message 'Enter the target computer Local Administrator credentials'
        $session = New-PSSession -ComputerName $ServerIP -Credential $domainCred -ErrorAction Stop
        $serverDomain = Invoke-Command -Session $session -ScriptBlock {
            (Get-CimInstance Win32_ComputerSystem).Domain
        } -ErrorAction Stop
        if ($serverDomain -ne $domainName) { throw 'Wrong domain.' }
        Write-ActivityLog -Session $session -Task "Checking connectivity to $ComputerIP"
        $isConnected = Invoke-Command -Session $session -ScriptBlock {
            param([string]$targetIP)
            Test-Connection -ComputerName $targetIP -Count 2 -Quiet
        } -ArgumentList $ComputerIP -ErrorAction Stop
        if (-not $isConnected) { throw "Target $ComputerIP is not contactable." }
        Write-ActivityLog -Session $session -Task "Joining $ComputerIP to $domainName"
        Invoke-Command -Session $session -ScriptBlock {
            param([string]$targetIP, [string]$domain, $domainCredential, $localCredential)
            $result = Add-Computer -ComputerName $targetIP -DomainName $domain -Credential $domainCredential `
                -LocalCredential $localCredential -PassThru -Verbose -ErrorAction Stop
            if (-not $result.HasSucceeded) { throw 'Domain join failed.' }
            $result
        } -ArgumentList $ComputerIP, $domainName, $domainCred, $localCred -ErrorAction Stop
        Write-ActivityLog -Session $session -Task "Domain join command completed for $ComputerIP"
        Write-Host 'Restart the target computer to complete the domain join.'
    }
    catch { Write-Error "Domain join failed: $_" }
    finally {
        if ($null -ne $session) { Remove-PSSession -Session $session }
    }
}

# Configures the DHCP service on Windows Server 2022.
function Set-DHCPConfiguration {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ServerIP # The IP address or hostname of the Domain Controller.
    )
    $session = $null
    $domainName = 'HZmicksandmacks.local'
    try {
        $cred = Get-Credential -Message 'Enter the Domain Administrator credentials'
        $session = New-PSSession -ComputerName $ServerIP -Credential $cred -ErrorAction Stop
        $serverDomain = Invoke-Command -Session $session -ScriptBlock {
            (Get-CimInstance Win32_ComputerSystem).Domain
        } -ErrorAction Stop
        if ($serverDomain -ne $domainName) { throw 'Wrong domain.' }
        Write-ActivityLog -Session $session -Task 'Starting DHCP server configuration'
        Invoke-Command -Session $session -ScriptBlock {
            param([string]$domainName)
            $serverIP = '10.1.1.10'
            $scopeID = '10.1.1.0'
            $subnetMask = '255.255.255.0'
            $startRange = '10.1.1.100'
            $endRange = '10.1.1.200'
            # Confirm the planned static server address is present.
            Get-NetIPAddress -IPAddress $serverIP -ErrorAction Stop | Out-Null
            if (-not (Get-WindowsFeature -Name DHCP).Installed) {
                $result = Install-WindowsFeature -Name DHCP -IncludeManagementTools -ErrorAction Stop
                if (-not $result.Success) { throw 'DHCP installation failed.' }
            }
            Import-Module DhcpServer -ErrorAction Stop
            $serverName = "$env:COMPUTERNAME.$domainName"
            $authorizedServer = Get-DhcpServerInDC -ErrorAction Stop | Where-Object {
                $_.IPAddress -eq $serverIP -and $_.DnsName -eq $serverName
            }
            if (-not $authorizedServer) {
                Add-DhcpServerInDC -DnsName $serverName -IPAddress $serverIP -ErrorAction Stop
            }
            # Check existing DHCP address pools.
            $existingScopes = Get-DhcpServerv4Scope -ErrorAction Stop
            $existingScopes | Format-Table ScopeId, Name, StartRange, EndRange, State
            $existingScope = $existingScopes | Where-Object { $_.ScopeId -eq $scopeID }
            if (-not $existingScope) {
                Add-DhcpServerv4Scope -Name 'Mick and Macks DHCP Scope' -StartRange $startRange `
                    -EndRange $endRange -SubnetMask $subnetMask -State Active -ErrorAction Stop
            }
            else {
                if ($existingScope.StartRange -ne $startRange -or $existingScope.EndRange -ne $endRange -or
                    $existingScope.SubnetMask -ne $subnetMask) {
                    throw 'Existing DHCP scope has different network settings.'
                }
                Set-DhcpServerv4Scope -ScopeId $scopeID -State Active -ErrorAction Stop
            }
            Set-DhcpServerv4OptionValue -ScopeId $scopeID -DnsServer $serverIP `
                -DnsDomain $domainName -ErrorAction Stop
            Restart-Service -Name DHCPServer -ErrorAction Stop
            Get-DhcpServerv4Scope -ScopeId $scopeID
            Get-DhcpServerv4OptionValue -ScopeId $scopeID
            Get-DhcpServerv4ScopeStatistics -ScopeId $scopeID
        } -ArgumentList $domainName -ErrorAction Stop
        Write-ActivityLog -Session $session -Task 'DHCP server configuration completed'
    }
    catch { Write-Error "DHCP configuration failed: $_" }
    finally {
        if ($null -ne $session) { Remove-PSSession -Session $session }
    }
}

# Retrieves the ten most recent System errors and saves them to a text file.
function Get-TopSystemErrors {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ComputerIP # The IP address or hostname of the target domain computer.
    )
    $session = $null
    try {
        $cred = Get-Credential -Message 'Enter the Domain Administrator credentials'
        $session = New-PSSession -ComputerName $ComputerIP -Credential $cred -ErrorAction Stop
        Write-ActivityLog -Session $session -Task 'Retrieving top ten System errors'
        Invoke-Command -Session $session -ScriptBlock {
            $logDirectory = 'C:\myLogs'
            if (-not (Test-Path $logDirectory)) {
                New-Item -Path $logDirectory -ItemType Directory -ErrorAction Stop | Out-Null
            }
            # Level 2 represents Error events in the Windows event log.
            $events = Get-WinEvent -FilterHashtable @{ LogName = 'System'; Level = 2 } -MaxEvents 10 -ErrorAction Stop
            $events | Select-Object TimeCreated, Id, ProviderName, LevelDisplayName, Message |
                Format-List | Out-File -FilePath "$logDirectory\toptenerrors.txt" -Width 200 -ErrorAction Stop
            Get-Content "$logDirectory\toptenerrors.txt"
        } -ErrorAction Stop
        Write-ActivityLog -Session $session -Task 'System error report completed'
    }
    catch { Write-Error "System error report failed: $_" }
    finally {
        if ($null -ne $session) { Remove-PSSession -Session $session }
    }
}

# Registers a daily disk cleanup task at 6 AM on a local or remote computer.
function Register-DiskCleanupTask {
    param(
        [string]$ComputerIP = 'localhost' # The target computer; defaults to localhost.
    )
    $session = $null
    try {
        $taskScript = {
            # Only configure computers in the assessment domain.
            if ((Get-CimInstance Win32_ComputerSystem).Domain -ne 'HZmicksandmacks.local') {
                throw 'Target is outside the assessment domain.'
            }
            $cleanupPath = "$env:SystemRoot\System32\cleanmgr.exe"
            if (-not (Test-Path $cleanupPath)) { throw 'Disk Cleanup is not installed on the target.' }
            # Create the action and daily trigger.
            $action = New-ScheduledTaskAction -Execute $cleanupPath -Argument '/verylowdisk'
            $trigger = New-ScheduledTaskTrigger -Daily -At '6:00 AM'
            Register-ScheduledTask -TaskName 'MickAndMacksDiskCleanup' -Action $action -Trigger $trigger `
                -User 'SYSTEM' -RunLevel Highest -Force -ErrorAction Stop
            Get-ScheduledTask -TaskName 'MickAndMacksDiskCleanup'
        }
        if ($ComputerIP -eq 'localhost') {
            if ((Get-CimInstance Win32_ComputerSystem).Domain -ne 'HZmicksandmacks.local') {
                throw 'Local computer is outside the assessment domain.'
            }
            Write-ActivityLog -Task 'Registering daily disk cleanup task'
            & $taskScript
            Write-ActivityLog -Task 'Daily disk cleanup task registered'
        }
        else {
            $cred = Get-Credential -Message 'Enter the Domain Administrator credentials'
            $session = New-PSSession -ComputerName $ComputerIP -Credential $cred -ErrorAction Stop
            Write-ActivityLog -Session $session -Task 'Registering daily disk cleanup task'
            Invoke-Command -Session $session -ScriptBlock $taskScript -ErrorAction Stop
            Write-ActivityLog -Session $session -Task 'Daily disk cleanup task registered'
        }
    }
    catch { Write-Error "Disk cleanup task registration failed: $_" }
    finally {
        if ($null -ne $session) { Remove-PSSession -Session $session }
    }
}

# Deploys the network drive mapping script using Group Policy.
function Set-NetworkDriveGPO {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ServerIP, # The target Domain Controller.
        [string]$ScriptPath = '.\Map-NetworkDrive.ps1' # The local mapping script.
    )
    $session = $null
    try {
        $scriptContent = Get-Content -LiteralPath $ScriptPath -Raw -ErrorAction Stop
        $cred = Get-Credential -Message 'Enter the Domain Administrator credentials'
        $session = New-PSSession -ComputerName $ServerIP -Credential $cred -ErrorAction Stop
        Write-ActivityLog -Session $session -Task 'Starting network drive GPO deployment'
        Invoke-Command -Session $session -ScriptBlock {
            param([string]$scriptContent)
            $ErrorActionPreference = 'Stop'
            Import-Module ActiveDirectory
            Import-Module GroupPolicy
            $domain = Get-ADDomain
            if ($domain.DNSRoot -ne 'HZmicksandmacks.local' -or $env:COMPUTERNAME -ne 'SERVER1') {
                throw 'Target must be Server1 in the assessment domain.'
            }
            $gpoName = 'Map Network Drive'
            $server = $domain.PDCEmulator
            $gpo = Get-GPO -Name $gpoName -Domain $domain.DNSRoot -Server $server -ErrorAction SilentlyContinue
            if ($null -eq $gpo) {
                $gpo = New-GPO -Name $gpoName -Domain $domain.DNSRoot -Server $server
            }
            # Locate the local SYSVOL directory to avoid a remote authentication double hop.
            $sysvol = (Get-SmbShare -Name SYSVOL).Path
            $gpoId = '{' + $gpo.Id.ToString().ToUpper() + '}'
            $gpoPath = Join-Path $sysvol "$($domain.DNSRoot)\Policies\$gpoId"
            $scriptsPath = Join-Path $gpoPath 'User\Scripts'
            $logonPath = Join-Path $scriptsPath 'Logon'
            $gptPath = Join-Path $gpoPath 'GPT.INI'
            $gpoDN = "CN=$gpoId,CN=Policies,CN=System,$($domain.DistinguishedName)"
            $adGpo = Get-ADObject -Identity $gpoDN -Server $server `
                -Properties versionNumber,gPCUserExtensionNames
            # This dedicated GPO uses the Scripts client-side extension.
            $extension = '[{42B5FAAE-6536-11D2-AE5A-0000F87571E3}{40B66650-4972-11D1-A7CA-0000F87571E3}]'
            $extensions = [string]$adGpo.gPCUserExtensionNames
            if ($extensions -notmatch '42B5FAAE-6536-11D2-AE5A-0000F87571E3') {
                $extensions += $extension
            }
            $gptContent = Get-Content -LiteralPath $gptPath -Raw
            if ($gptContent -notmatch '(?m)^Version=(\d+)\s*$') {
                throw 'Cannot read the GPO version from GPT.INI.'
            }
            $version = [long]$adGpo.versionNumber
            if ($version -ne [long]$Matches[1]) {
                throw 'The AD and SYSVOL GPO versions do not match.'
            }
            # Back up the existing policy before changing its script configuration.
            $backupPath = 'C:\myLogs\GPOBackups'
            New-Item -Path $backupPath -ItemType Directory -Force | Out-Null
            Backup-GPO -Guid $gpo.Id -Path $backupPath -Domain $domain.DNSRoot -Server $server | Out-Null
            New-Item -Path $logonPath -ItemType Directory -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $logonPath 'Map-NetworkDrive.ps1') `
                -Value $scriptContent -Encoding UTF8
            # Register the PowerShell logon script using its relative filename.
            $scriptSettings = @('[Logon]', '0CmdLine=Map-NetworkDrive.ps1', '0Parameters=')
            Set-Content -LiteralPath (Join-Path $scriptsPath 'psscripts.ini') `
                -Value $scriptSettings -Encoding Unicode
            # Increase the user policy version while preserving the computer policy version.
            $userVersion = (($version -shr 16) + 1) -band 65535
            $newVersion = ($userVersion -shl 16) -bor ($version -band 65535)
            $gptContent = $gptContent -replace '(?m)^Version=\d+[^\S\r\n]*', "Version=$newVersion"
            Set-Content -LiteralPath $gptPath -Value $gptContent -Encoding ASCII -NoNewline
            Set-ADObject -Identity $gpoDN -Server $server -Replace @{
                versionNumber = [int]$newVersion
                gPCUserExtensionNames = $extensions
            }
            # Link the policy to the three assessment OUs if not already linked.
            foreach ($ouName in @('HR', 'Admin', 'Staff')) {
                $ouDN = "OU=$ouName,$($domain.DistinguishedName)"
                $links = (Get-GPInheritance -Target $ouDN -Domain $domain.DNSRoot -Server $server).GpoLinks
                if (-not ($links | Where-Object { $_.GpoId -eq $gpo.Id })) {
                    New-GPLink -Guid $gpo.Id -Target $ouDN -Domain $domain.DNSRoot `
                        -Server $server -LinkEnabled Yes | Out-Null
                }
                else {
                    Set-GPLink -Guid $gpo.Id -Target $ouDN -Domain $domain.DNSRoot `
                        -Server $server -LinkEnabled Yes | Out-Null
                }
                Write-Host "GPO linked to $ouName."
            }
            Get-GPO -Guid $gpo.Id -Domain $domain.DNSRoot -Server $server
            Get-Content -LiteralPath (Join-Path $scriptsPath 'psscripts.ini')
        } -ArgumentList $scriptContent -ErrorAction Stop
        Write-ActivityLog -Session $session -Task 'Network drive GPO deployment completed'
        Write-Host 'Network drive GPO deployment completed.' -ForegroundColor Green
    }
    catch { Write-Error "Network drive GPO deployment failed: $_" }
    finally {
        if ($null -ne $session) { Remove-PSSession -Session $session }
    }
}

Export-ModuleMember -Function @(
    'Write-ActivityLog',
    'Test-ServerConnection',
    'Install-DomainController',
    'Connect-DomainComputer',
    'New-DomainOU',
    'Import-DomainUsers',
    'Join-DomainComputer',
    'Set-DHCPConfiguration',
    'Get-TopSystemErrors',
    'Register-DiskCleanupTask',
    'Set-NetworkDriveGPO'
)
