function connect-to-computer{
	param(
		[string]
	)	

	$ServerIP = Read-Host "Enter the Server IP address (e.g., 192.168.115.165)"

	Write-Host "Starting local WinRM service"
	Enable-PSRemoting -Force -SkipNetworkProfileCheck | Out-Null
	Start-Service WinRM -ErrorAction SilentlyContinue

	Set-Item WSMan:\localhost\Client\TrustedHosts -Value $ServerIP -Force
	Set-NetFirewallProfile -Profile Domain,Public,Private -Enabled False

	Write-Host "=== CONNECTING TO SERVER ===" -ForegroundColor Cyan

	$cred = Get-Credential -Message "Enter the Server Administrator credentials ($ServerIP)"
	$session = New-PSSession -ComputerName $ServerIP -Credential $cred

	Enter-PSSession -Session $session
	
}

Export-ModuleMember -Function @('connect-to-computer')