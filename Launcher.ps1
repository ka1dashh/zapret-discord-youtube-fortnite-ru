[CmdletBinding()]
param([ValidateSet('Menu','Install','Check','Start')][string]$Action='Menu',
      [ValidateRange(1,7)][int]$Mask=7)
$ErrorActionPreference='Stop'
$root=$PSScriptRoot
$runtime=Join-Path $root 'runtime'
$archive='zapret-discord-youtube-2.0.0.zip'
$url='https://github.com/Flowseal/zapret-discord-youtube/releases/download/2.0.0/'+$archive
$digest='D684DD566FF286A4C4FC5615E06455058859F01E98142E2853468A9509AC3D70'
$files=(Get-Content -LiteralPath (Join-Path $root 'files.json') -Raw | ConvertFrom-Json).PSObject.Properties
$admin=([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
function Test-EngineFiles([string]$base){
    $bad=@()
    foreach($f in $files){
        if($f.Name -notmatch '^(bin|lua)/[a-zA-Z0-9_-]+\.[a-zA-Z0-9]+$'){throw 'Неверный путь в files.json'}
        $path=Join-Path $base $f.Name
        if(!(Test-Path -LiteralPath $path -PathType Leaf)){$bad+="Отсутствует $($f.Name)"}
        elseif((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ne $f.Value){$bad+="Файл отличается от оригинала: $($f.Name)"}
    }
    if($bad.Count){throw (($bad -join [Environment]::NewLine)+[Environment]::NewLine+'Проверьте карантин и источник файлов. Для восстановления выберите 1 в обычном окне.')}
    foreach($dir in @('bin','lua')){
        foreach($item in Get-ChildItem -LiteralPath (Join-Path $base $dir) -Force){
            if($item.PSIsContainer -or ($dir+'/'+$item.Name) -notin $files.Name){throw "Лишний файл в $dir — $($item.Name). Распакуйте проект в чистую папку."}
        }
    }
}
function Assert-Available {
    if(Get-Process -Name winws,winws2 -ErrorAction SilentlyContinue){throw 'Zapret уже запущен. Закройте его окно или остановите свою службу перед повторным запуском.'}
}
function Install-Engine {
    if($admin){throw 'Установку выполняйте обычным двойным щелчком по START.cmd без прав администратора.'}
    Assert-Available
    $tmp=Join-Path $root ('stage-'+[guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($tmp)
    try{
        $zip=Join-Path $root $archive
        if(!(Test-Path -LiteralPath $zip)){
            $zip=Join-Path $tmp $archive
            Write-Host "Загружаю $url"
            [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
            Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $zip -TimeoutSec 90
        }
        if((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -ne $digest){throw 'SHA-256 архива не совпал. Установка отменена. Уберите чужой ZIP и скачайте заново.'}
        $unpacked=Join-Path $tmp 'src'
        Expand-Archive -LiteralPath $zip -DestinationPath $unpacked
        $ready=Join-Path $tmp 'verified'
        [void][IO.Directory]::CreateDirectory($ready)
        foreach($d in @('bin','lua')){
            Copy-Item -LiteralPath (Join-Path $unpacked "zapret-discord-youtube-2.0.0\$d") -Destination $ready -Recurse
        }
        Test-EngineFiles $ready
        $backup=Join-Path $root ('old-'+[guid]::NewGuid().ToString('N'))
        if(Test-Path -LiteralPath $runtime){Move-Item -LiteralPath $runtime -Destination $backup}
        try{Move-Item -LiteralPath $ready -Destination $runtime}
        catch{if(Test-Path -LiteralPath $backup){Move-Item -LiteralPath $backup -Destination $runtime};throw}
        Write-Host 'Готово. Для проверки выберите 2. Для запуска откройте START.cmd от имени администратора.' -ForegroundColor Green
    }finally{
        if([IO.Path]::GetDirectoryName($tmp) -eq $root -and [IO.Path]::GetFileName($tmp) -match '^stage-[a-f0-9]{32}$'){
            Remove-Item -LiteralPath $tmp -Recurse -Force
        }
    }
}
function Get-ProfileArguments([int]$m){
    $tcp=@(); $udp=@()
    $options=@('--lua-init=@..\lua\blobs.lua','--lua-init=@..\lua\zapret-lib.lua','--lua-init=@..\lua\zapret-antidpi.lua')
    $rules=@()
    $discord='discord.com,discord.gg,discordapp.com,discordapp.net,discord.media,discordcdn.com,discordstatus.com,discord.co,discord.gift,discordsays.com,discordactivities.com,discord-attachments-uploads-prd.storage.googleapis.com'
    $youtube='youtube.com,youtube-nocookie.com,youtu.be,googlevideo.com,ytimg.com,youtubei.googleapis.com,youtube.googleapis.com,yt3.ggpht.com,yt3.googleusercontent.com'
    $hosts=@()
    if($m -band 1){$hosts+=$discord}
    if($m -band 2){$hosts+=$youtube}
    if($hosts.Count){
        $udp+='443';$tcp+='443'
        $rules+=@('--name=WebQUIC','--filter-udp=443',('--hostlist-domains='+($hosts -join ',')),'--payload=quic_initial','--lua-desync=fake:blob=quic_google2:repeats=4','--lua-desync=fake:blob=quic_google3:repeats=1','--lua-desync=send:repeats=1:dir=out','--new')
    }
    if($m -band 1){
        $udp+='19294-19344,50000-50100';$tcp+='2053,2083,2087,2096,8443'
        $rules+=@('--name=DiscordVoice','--filter-udp=19294-19344,50000-50100','--filter-l7=discord,stun','--payload=discord_ip_discovery,stun','--lua-desync=fake:blob=ACTIVE_DISCORD:repeats=6','--lua-desync=fake:blob=quic_google2:repeats=3','--new')
        $rules+=@('--name=DiscordMedia','--filter-tcp=2053,2083,2087,2096,8443','--hostlist-domains=discord.media','--payload=tls_client_hello','--lua-desync=fake:blob=fake_default_tls:tls_mod=rnd,dupsid,sni=www.google.com:tcp_ts=-600000:ip_id=zero:repeats=5','--lua-desync=fakedsplit:pos=1,sld+1,midsld+1:tcp_ts=-600000:nofake4:ip_id=zero:repeats=5','--new')
        $rules+=@('--name=DiscordTLS','--filter-tcp=443',"--hostlist-domains=$discord",'--payload=tls_client_hello','--lua-desync=fake:blob=stun2:tcp_ts=-600000:repeats=6','--lua-desync=fake:blob=tls_google2:tcp_ts=-600000:repeats=6','--lua-desync=fakedsplit:tcp_ts=-600000:repeats=6','--new')
    }
    if($m -band 2){
        $options+=@('--wf-tcp-empty=1','--ipcache-hostname=1','--lua-init=@..\lua\wssize-compensate.lua','--lua-init=@..\lua\wssize-retry.lua')
        $rules+=@('--name=VideoWS','--filter-tcp=443','--hostlist-domains=googlevideo.com','--payload=all','--in-range=-s1','--lua-desync=wssize_first_retry','--lua-desync=wssize_compensate','--in-range=x','--lua-desync=wssize:wsize=1:scale=1','--payload=tls_client_hello','--lua-desync=multidisorder:pos=1,midsld-1:ip_id=zero','--new')
        $rules+=@('--name=YouTube','--filter-tcp=443',"--hostlist-domains=$youtube",'--payload=tls_client_hello','--lua-desync=fake:blob=fake_default_tls:tls_mod=rnd,dupsid,sni=www.google.com:tcp_ts=-600000:ip_id=zero:repeats=6','--lua-desync=fakedsplit:pos=1,sld+1,midsld+1:tcp_ts=-600000:seqovl=620:nofake4:ip_id=zero:repeats=5','--new')
    }
    if($m -band 4){
        $ports='9003-9096,9108,15002-15102,15108'
        $udp+=$ports
        $rules+=@('--name=Fortnite',"--filter-udp=$ports",'--ipset-exclude-ip=0.0.0.0/8,10.0.0.0/8,100.64.0.0/10,127.0.0.0/8,169.254.0.0/16,172.16.0.0/12,192.168.0.0/16,224.0.0.0/4,240.0.0.0/4,::1/128,::/128,fc00::/7,fe80::/10','--out-range=-n2','--payload=all','--lua-desync=fake:blob=ACTIVE_GAME:repeats=12:payload=all','--new')
    }
    if($tcp.Count){'--wf-tcp-out='+($tcp -join ',')}
    '--wf-udp-out='+($udp -join ',')
    $options
    $rules[0..($rules.Count-2)]
}
function Invoke-Profile([int]$m,[bool]$check){
    $argv=@(Get-ProfileArguments $m)
    $engine=Join-Path $runtime 'bin\winws2.exe'
    if($check){
        $result=& $engine --dry-run @argv 2>&1
        if($LASTEXITCODE -ne 0){throw ($result -join [Environment]::NewLine)}
        Write-Host "Профиль $m — параметры проверены" -ForegroundColor Green
    }else{
        Assert-Available
        Write-Host 'Оставьте окно открытым. Чтобы остановить фильтр, закройте окно.' -ForegroundColor Cyan
        & $engine @argv
        if($LASTEXITCODE -ne 0){throw "Код ошибки $LASTEXITCODE. См. вывод выше. Проверьте права, WinDivert и другие экземпляры Zapret."}
    }
}
try{
    if($Action -eq 'Menu'){
        Write-Host 'ZAPRET RU   /   0.1.0-beta.1' -ForegroundColor Cyan
        Write-Host '1  Установить или восстановить компоненты Flowseal 2.0.0'
        Write-Host '2  Проверить файлы и 7 профилей без запуска фильтра'
        Write-Host '3  Запустить профиль (права администратора)'
        Write-Host '0  Выход'
        switch(Read-Host 'Выберите действие'){
            '1' {$Action='Install'}
            '2' {$Action='Check'}
            '3' {$Action='Start'
                Write-Host '1  Discord              2  YouTube              3  Discord + YouTube'
                Write-Host '4  Fortnite             5  Discord + Fortnite    6  YouTube + Fortnite'
                Write-Host '7  Все три сервиса'
                $choice=Read-Host 'Номер профиля'
                if($choice -notmatch '^[1-7]$'){throw 'Нужна цифра от 1 до 7.'}
                $Mask=[int]$choice
            }
            '0' {return}
            default {throw 'Нужна цифра от 0 до 3.'}
        }
    }
    if($Action -eq 'Install'){Install-Engine;return}
    if(!(Test-Path -LiteralPath $runtime)){throw 'Компоненты ещё не установлены. Откройте START.cmd обычным двойным щелчком и выберите 1.'}
    Test-EngineFiles $runtime
    Push-Location -LiteralPath (Join-Path $runtime 'bin')
    try{
        if($Action -eq 'Check'){foreach($m in 1..7){Invoke-Profile $m $true}}
        else{
            if(!$admin){throw 'Откройте START.cmd от имени администратора и выберите 3.'}
            Invoke-Profile $Mask $true
            Invoke-Profile $Mask $false
        }
    }finally{Pop-Location}
}catch{Write-Host $_.Exception.Message -ForegroundColor Red;exit 1}

