<# : batch
@echo off
set "JETTAE_PATH=%~f0"
set "JETTAE_ARG=%~1"
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -Command "iex ([IO.File]::ReadAllText($env:JETTAE_PATH, [Text.Encoding]::UTF8))"
exit /b
#>
# ---------------------------------------------------------------
#  토스트 알림 (Windows)  -  시간이 되면 화면 상단에 토스트 팝업
# ---------------------------------------------------------------
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, System.Drawing
$APP_VERSION = '1.4'
$UPD_BASE = 'https://raw.githubusercontent.com/elaineyr2858-droid/toast-alarm/main'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch {}

$created = $false
$script:mtx = New-Object System.Threading.Mutex($true, 'Local\ToastAlarm_v1', [ref]$created)
if (-not $created) {
  [System.Windows.MessageBox]::Show("토스트 알림이 이미 실행 중이에요.`n화면 오른쪽 아래 트레이(^)의 토스터 아이콘을 눌러 주세요.", '토스트 알림') | Out-Null
  exit
}

$script:dir   = Join-Path $env:APPDATA 'ToastAlarm'
try {
  $oldDir = Join-Path $env:APPDATA 'JettaeAlarm'
  if ((Test-Path $oldDir) -and -not (Test-Path $script:dir)) { Copy-Item $oldDir $script:dir -Recurse -Force }
} catch {}
$script:file  = Join-Path $script:dir 'alarms.json'
$script:sndf  = Join-Path $script:dir 'sound.txt'
$script:items = New-Object System.Collections.ArrayList
$script:toasts = New-Object System.Collections.ArrayList
$script:quitting = $false
$script:hintShown = $false
$script:lastMin = -1
$REP = @{ once = '한 번'; daily = '매일'; weekdays = '평일' }

function Esc([string]$s) { [System.Security.SecurityElement]::Escape($s) }

function Load-Items {
  try {
    if (Test-Path $script:file) {
      $arr = Get-Content $script:file -Raw -Encoding UTF8 | ConvertFrom-Json
      foreach ($x in $arr) {
        if ($x.id) {
          [void]$script:items.Add([pscustomobject]@{ id = [string]$x.id; time = [string]$x.time; msg = [string]$x.msg; rep = [string]$x.rep; on = [bool]$x.on; at = [long]$x.at })
        }
      }
    }
  } catch {}
}
function Save-Items {
  try {
    New-Item -ItemType Directory -Force -Path $script:dir | Out-Null
    ConvertTo-Json -InputObject @($script:items.ToArray()) -Depth 4 | Set-Content -Path $script:file -Encoding UTF8
  } catch {}
}

function NextAt([string]$time, [string]$rep, [datetime]$from) {
  $p = $time.Split(':')
  $d = $from.Date.AddHours([int]$p[0]).AddMinutes([int]$p[1])
  if ($d -le $from) { $d = $d.AddDays(1) }
  if ($rep -eq 'weekdays') {
    while ($d.DayOfWeek -eq [DayOfWeek]::Saturday -or $d.DayOfWeek -eq [DayOfWeek]::Sunday) { $d = $d.AddDays(1) }
  }
  return $d
}
function LeftText([long]$ticks) {
  $min = [Math]::Round([TimeSpan]::FromTicks($ticks - (Get-Date).Ticks).TotalMinutes)
  if ($min -lt 1) { return '곧' }
  $dd = [Math]::Floor($min / 1440); $h = [Math]::Floor(($min % 1440) / 60); $m = $min % 60
  $s = ''
  if ($dd -gt 0) { $s += "${dd}일 "; $m = 0 }
  if ($h -gt 0) { $s += "${h}시간 " }
  if ($m -gt 0) { $s += "${m}분" }
  return ($s.Trim() + ' 남음')
}

$KO = [Globalization.CultureInfo]::GetCultureInfo('ko-KR')
function DayLabel([datetime]$d) {
  $diff = ($d.Date - (Get-Date).Date).Days
  if ($diff -eq 0) { return '오늘' }
  if ($diff -eq 1) { return '내일' }
  if ($diff -eq 2) { return '모레' }
  if ($d.Year -ne (Get-Date).Year) { return $d.ToString('yyyy년 M월 d일 (ddd)', $KO) }
  return $d.ToString('M월 d일 (ddd)', $KO)
}

# ---------- 공통 스타일 ----------
$resXaml = @'
<ResourceDictionary xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">
  <Style x:Key="Pill" TargetType="Button">
    <Setter Property="Background" Value="White"/>
    <Setter Property="Foreground" Value="#17203D"/>
    <Setter Property="BorderBrush" Value="#3317203D"/>
    <Setter Property="BorderThickness" Value="1"/>
    <Setter Property="Padding" Value="16,0"/>
    <Setter Property="Height" Value="40"/>
    <Setter Property="FontSize" Value="14"/>
    <Setter Property="Cursor" Value="Hand"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="Button">
          <Border x:Name="b" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="20" Padding="{TemplateBinding Padding}" SnapsToDevicePixels="True">
            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Opacity" Value="0.85"/></Trigger>
            <Trigger Property="IsPressed" Value="True"><Setter TargetName="b" Property="Opacity" Value="0.7"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>
  <Style x:Key="Dark" TargetType="Button" BasedOn="{StaticResource Pill}">
    <Setter Property="Background" Value="#17203D"/>
    <Setter Property="Foreground" Value="White"/>
    <Setter Property="BorderThickness" Value="0"/>
    <Setter Property="FontWeight" Value="Bold"/>
  </Style>
  <Style x:Key="Link" TargetType="Button">
    <Setter Property="Foreground" Value="#2F6FC4"/>
    <Setter Property="FontWeight" Value="Bold"/>
    <Setter Property="FontSize" Value="13"/>
    <Setter Property="Cursor" Value="Hand"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="Button">
          <Border Background="Transparent" Padding="4,8"><ContentPresenter/></Border>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>
  <Style x:Key="Seg" TargetType="RadioButton">
    <Setter Property="Foreground" Value="#17203D"/>
    <Setter Property="FontSize" Value="14"/>
    <Setter Property="Margin" Value="0,0,8,0"/>
    <Setter Property="Cursor" Value="Hand"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="RadioButton">
          <Border x:Name="b" Background="White" BorderBrush="#3317203D" BorderThickness="1" CornerRadius="20" Padding="18,0" Height="40">
            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsChecked" Value="True">
              <Setter TargetName="b" Property="Background" Value="#17203D"/>
              <Setter TargetName="b" Property="BorderBrush" Value="#17203D"/>
              <Setter Property="Foreground" Value="White"/>
            </Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>
  <Style x:Key="Theme" TargetType="RadioButton">
    <Setter Property="Foreground" Value="#17203D"/>
    <Setter Property="Margin" Value="0,0,8,8"/>
    <Setter Property="Cursor" Value="Hand"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="RadioButton">
          <Border x:Name="b" Background="White" BorderBrush="#2617203D" BorderThickness="1.5" CornerRadius="16" Padding="12">
            <ContentPresenter/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsChecked" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="#17203D"/><Setter TargetName="b" Property="BorderThickness" Value="2.5"/></Trigger>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#F7F9FC"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>
  <Style x:Key="Fold" TargetType="ToggleButton">
    <Setter Property="Cursor" Value="Hand"/>
    <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="ToggleButton">
          <Border Background="Transparent" Padding="0,10">
            <ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}"/>
          </Border>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>
  <Style x:Key="Field" TargetType="TextBox">
    <Setter Property="Foreground" Value="#17203D"/>
    <Setter Property="BorderBrush" Value="#3317203D"/>
    <Setter Property="CaretBrush" Value="#17203D"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="TextBox">
          <Border x:Name="b" Background="White" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1.5" CornerRadius="14" Padding="14,0">
            <ScrollViewer x:Name="PART_ContentHost" VerticalAlignment="Center"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="#3D7FD8"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>
  <Style x:Key="Lbl" TargetType="TextBlock">
    <Setter Property="FontSize" Value="13"/>
    <Setter Property="FontWeight" Value="Bold"/>
    <Setter Property="Foreground" Value="#17203D"/>
    <Setter Property="Margin" Value="0,18,0,8"/>
  </Style>
  <LinearGradientBrush x:Key="Grad" StartPoint="0,0" EndPoint="1,1">
    <GradientStop Color="#8FCAF5" Offset="0"/>
    <GradientStop Color="#C8C2FF" Offset="0.55"/>
    <GradientStop Color="#F6B5D0" Offset="1"/>
  </LinearGradientBrush>
</ResourceDictionary>
'@

# ---------- 메인 창 ----------
$mainXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
  Title="토스트 알림" Width="520" Height="940" MinWidth="420" MinHeight="500" WindowStartupLocation="CenterScreen"
  FontFamily="Pretendard, Malgun Gothic" Foreground="#17203D">
  <Window.Background>
    <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
      <GradientStop Color="#F3F9FE" Offset="0"/>
      <GradientStop Color="#F7F4FF" Offset="0.5"/>
      <GradientStop Color="#FDF2F6" Offset="1"/>
    </LinearGradientBrush>
  </Window.Background>
  <Grid>
    <Canvas IsHitTestVisible="False" ClipToBounds="True">
      <Ellipse Canvas.Left="200" Canvas.Top="-40" Width="340" Height="320" Fill="#9FD3F7" Opacity="0.85"><Ellipse.Effect><BlurEffect Radius="110"/></Ellipse.Effect></Ellipse>
      <Ellipse Canvas.Left="-90" Canvas.Top="380" Width="320" Height="300" Fill="#F8BCD5" Opacity="0.85"><Ellipse.Effect><BlurEffect Radius="110"/></Ellipse.Effect></Ellipse>
      <Ellipse Canvas.Left="250" Canvas.Top="560" Width="280" Height="260" Fill="#CFD0FF" Opacity="0.9"><Ellipse.Effect><BlurEffect Radius="110"/></Ellipse.Effect></Ellipse>
    </Canvas>
    <ScrollViewer VerticalScrollBarVisibility="Auto">
      <StackPanel Margin="28,26,28,28">
        <StackPanel Orientation="Horizontal">
          <Image x:Name="Logo" Width="56" Height="56" Margin="0,0,14,0" VerticalAlignment="Center"/>
          <TextBlock FontSize="40" FontWeight="Light" VerticalAlignment="Center"><Run FontWeight="Bold" Text="토스트"/><Run Text=" 알림"/></TextBlock>
        </StackPanel>
        <TextBlock Text="시간이 되면 다른 창 위, 화면 상단에 잠깐 떴다가 사라져요." Foreground="#4A5578" FontSize="14" Margin="0,6,0,20" TextWrapping="Wrap"/>
        <Border x:Name="UpdBar" Visibility="Collapsed" CornerRadius="18" Padding="16,12" Margin="0,0,0,16" BorderBrush="#F2FFFFFF" BorderThickness="1">
          <Border.Background><LinearGradientBrush StartPoint="0,0" EndPoint="1,0"><GradientStop Color="#E68FCAF5" Offset="0"/><GradientStop Color="#E6C8C2FF" Offset="0.55"/><GradientStop Color="#E6F6B5D0" Offset="1"/></LinearGradientBrush></Border.Background>
          <DockPanel>
            <Button x:Name="BtnUpd" DockPanel.Dock="Right" Style="{DynamicResource Dark}" Content="업데이트하기" Height="40"/>
            <StackPanel VerticalAlignment="Center" Margin="0,0,12,0">
              <TextBlock x:Name="TxtUpd" FontSize="15" FontWeight="Bold" Foreground="#17203D"/>
              <TextBlock FontSize="12.5" Foreground="#17203D" Text="등록한 알림과 설정은 그대로 남아요." Margin="0,2,0,0"/>
            </StackPanel>
          </DockPanel>
        </Border>

        <Border Background="#D9FFFFFF" CornerRadius="24" Padding="22,6,22,18" BorderBrush="#F2FFFFFF" BorderThickness="1">
          <Border.Effect><DropShadowEffect BlurRadius="40" ShadowDepth="8" Opacity="0.12" Color="#3C5A96"/></Border.Effect>
          <StackPanel>
            <TextBlock Style="{DynamicResource Lbl}" x:Name="LblDate" Text="날짜"/>
            <Grid>
              <TextBox x:Name="TxtDate" Style="{DynamicResource Field}" Height="56" FontSize="20" FontWeight="SemiBold" IsReadOnly="True" Cursor="Hand"/>
              <Button x:Name="BtnCal" Style="{DynamicResource Link}" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,12,0" ToolTip="달력 열기">
                <Viewbox Width="22" Height="22"><Canvas Width="24" Height="24"><Path Data="M4,6 L20,6 L20,20 L4,20 Z M4,10 L20,10 M8,3 L8,7 M16,3 L16,7" Stroke="#17203D" StrokeThickness="2" StrokeLineJoin="Round" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/></Canvas></Viewbox>
              </Button>
              <Popup x:Name="CalPop" PlacementTarget="{Binding ElementName=TxtDate}" Placement="Bottom" StaysOpen="False" AllowsTransparency="True" VerticalOffset="6">
                <Border Background="White" CornerRadius="16" Padding="10" BorderBrush="#3317203D" BorderThickness="1">
                  <Calendar x:Name="Cal" BorderThickness="0" Background="White"/>
                </Border>
              </Popup>
            </Grid>
            <WrapPanel Margin="0,10,0,0">
              <RadioButton x:Name="D0" Style="{DynamicResource Seg}" GroupName="day" Content="오늘" Tag="0" Margin="0,0,8,6"/>
              <RadioButton x:Name="D1" Style="{DynamicResource Seg}" GroupName="day" Content="내일" Tag="1" Margin="0,0,8,6"/>
              <RadioButton x:Name="D2" Style="{DynamicResource Seg}" GroupName="day" Content="모레" Tag="2" Margin="0,0,8,6"/>
            </WrapPanel>
            <TextBlock Style="{DynamicResource Lbl}" Text="몇 시에 (예: 14:30)"/>
            <TextBox x:Name="TxtTime" Style="{DynamicResource Field}" Height="60" FontSize="30" FontWeight="SemiBold" MaxLength="5"/>
            <WrapPanel Margin="0,10,0,0">
              <Button x:Name="B5"  Style="{DynamicResource Pill}" Content="+5분"   Margin="0,0,8,6"/>
              <Button x:Name="B15" Style="{DynamicResource Pill}" Content="+15분"  Margin="0,0,8,6"/>
              <Button x:Name="B30" Style="{DynamicResource Pill}" Content="+30분"  Margin="0,0,8,6"/>
              <Button x:Name="B60" Style="{DynamicResource Pill}" Content="+1시간" Margin="0,0,8,6"/>
            </WrapPanel>
            <TextBlock Style="{DynamicResource Lbl}" Text="무엇을 알려 줄까요"/>
            <TextBox x:Name="TxtMsg" Style="{DynamicResource Field}" Height="48" FontSize="15" MaxLength="120"/>
            <TextBlock Style="{DynamicResource Lbl}" Text="반복"/>
            <WrapPanel>
              <RadioButton x:Name="ROnce" Style="{DynamicResource Seg}" GroupName="rep" Content="한 번" IsChecked="True"/>
              <RadioButton x:Name="RDaily" Style="{DynamicResource Seg}" GroupName="rep" Content="매일"/>
              <RadioButton x:Name="RWeek" Style="{DynamicResource Seg}" GroupName="rep" Content="평일"/>
            </WrapPanel>
            <TextBlock x:Name="TxtErr" Foreground="#C62D4A" FontSize="13" Margin="0,10,0,0" Visibility="Collapsed"/>
            <Button x:Name="BtnAdd" Style="{DynamicResource Dark}" Height="54" FontSize="16" Margin="0,18,0,0" Content="알림 추가   →"/>
            <DockPanel Margin="0,10,0,0">
              <CheckBox x:Name="ChkSound" Content="알림음" IsChecked="False" VerticalAlignment="Center" FontSize="13" Foreground="#17203D"/>
              <Button x:Name="BtnTest" Style="{DynamicResource Link}" Content="지금 미리 띄워 보기" HorizontalAlignment="Right"/>
            </DockPanel>
          </StackPanel>
        </Border>

        <Border Background="#D9FFFFFF" CornerRadius="24" Padding="22,10,22,10" BorderBrush="#F2FFFFFF" BorderThickness="1" Margin="0,18,0,0">
          <StackPanel>
            <ToggleButton x:Name="PopToggle" Style="{DynamicResource Fold}">
              <DockPanel>
                <TextBlock x:Name="PopArrow" DockPanel.Dock="Right" Text="펼치기 ▾" FontSize="13" FontWeight="Bold" Foreground="#2F6FC4" VerticalAlignment="Center"/>
                <StackPanel>
                  <TextBlock Text="팝업 설정" FontSize="15" FontWeight="Bold" Foreground="#17203D"/>
                  <TextBlock x:Name="TxtPopSum" FontSize="12.5" Foreground="#4A5578" Margin="0,2,0,0"/>
                </StackPanel>
              </DockPanel>
            </ToggleButton>
            <StackPanel x:Name="PopPanel" Visibility="Collapsed" Margin="0,0,0,10">
            <TextBlock Style="{DynamicResource Lbl}" Text="팝업 디자인"/>
            <UniformGrid Columns="2">
              <RadioButton x:Name="ThA" Style="{DynamicResource Theme}" GroupName="th" Tag="A">
                <StackPanel><Border Height="30" CornerRadius="15" BorderBrush="#D0FFFFFF" BorderThickness="1"><Border.Background><LinearGradientBrush StartPoint="0,0" EndPoint="1,0"><GradientStop Color="#8FCAF5" Offset="0"/><GradientStop Color="#C8C2FF" Offset="0.52"/><GradientStop Color="#F6B5D0" Offset="1"/></LinearGradientBrush></Border.Background></Border><TextBlock Text="A · 오로라 캡슐" FontSize="13" FontWeight="SemiBold" Margin="2,8,0,0"/></StackPanel>
              </RadioButton>
              <RadioButton x:Name="ThB" Style="{DynamicResource Theme}" GroupName="th" Tag="B">
                <StackPanel><Border Height="30" CornerRadius="10"><Border.Background><LinearGradientBrush StartPoint="0,0" EndPoint="1,1"><GradientStop Color="#242C60" Offset="0"/><GradientStop Color="#54266E" Offset="1"/></LinearGradientBrush></Border.Background></Border><TextBlock Text="B · 나이트 글로우" FontSize="13" FontWeight="SemiBold" Margin="2,8,0,0"/></StackPanel>
              </RadioButton>
              <RadioButton x:Name="ThC" Style="{DynamicResource Theme}" GroupName="th" Tag="C">
                <StackPanel><Border Height="30" CornerRadius="10"><Border.Background><LinearGradientBrush StartPoint="0,0" EndPoint="1,0"><GradientStop Color="#E25034" Offset="0"/><GradientStop Color="#D4266C" Offset="0.55"/><GradientStop Color="#8A2AD0" Offset="1"/></LinearGradientBrush></Border.Background></Border><TextBlock Text="C · 선셋 배너" FontSize="13" FontWeight="SemiBold" Margin="2,8,0,0"/></StackPanel>
              </RadioButton>
              <RadioButton x:Name="ThD" Style="{DynamicResource Theme}" GroupName="th" Tag="D">
                <StackPanel><Border Height="30" CornerRadius="12"><Border.Background><LinearGradientBrush StartPoint="0,0" EndPoint="1,1"><GradientStop Color="#7EE8D0" Offset="0"/><GradientStop Color="#70B0FF" Offset="1"/></LinearGradientBrush></Border.Background></Border><TextBlock Text="D · 민트 글래스" FontSize="13" FontWeight="SemiBold" Margin="2,8,0,0"/></StackPanel>
              </RadioButton>
            </UniformGrid>
            <TextBlock Style="{DynamicResource Lbl}" Text="움직임"/>
            <WrapPanel>
              <RadioButton x:Name="FxSlide"   Style="{DynamicResource Seg}" GroupName="fx" Content="스르륵 내려오기" Tag="slide"   Margin="0,0,8,8"/>
              <RadioButton x:Name="FxBounce"  Style="{DynamicResource Seg}" GroupName="fx" Content="통통 튀기"     Tag="bounce"  Margin="0,0,8,8"/>
              <RadioButton x:Name="FxShake"   Style="{DynamicResource Seg}" GroupName="fx" Content="흔들기"       Tag="shake"   Margin="0,0,8,8"/>
              <RadioButton x:Name="FxSparkle" Style="{DynamicResource Seg}" GroupName="fx" Content="반짝이기"     Tag="sparkle" Margin="0,0,8,8"/>
              <RadioButton x:Name="FxPulse"   Style="{DynamicResource Seg}" GroupName="fx" Content="두근두근"     Tag="pulse"   Margin="0,0,8,8"/>
              <RadioButton x:Name="FxPop"     Style="{DynamicResource Seg}" GroupName="fx" Content="톡 커지기"    Tag="pop"     Margin="0,0,8,8"/>
            </WrapPanel>
            <TextBlock Style="{DynamicResource Lbl}" Text="떠 있는 시간"/>
            <WrapPanel>
              <RadioButton x:Name="S2" Style="{DynamicResource Seg}" GroupName="secs" Content="2초" Tag="2"/>
              <RadioButton x:Name="S3" Style="{DynamicResource Seg}" GroupName="secs" Content="3초" Tag="3"/>
              <RadioButton x:Name="S5" Style="{DynamicResource Seg}" GroupName="secs" Content="5초" Tag="5"/>
            </WrapPanel>
            <TextBlock FontSize="12.5" Foreground="#4A5578" Margin="0,10,0,0" TextWrapping="Wrap" Text="디자인이나 움직임을 고르면 화면 상단에 바로 미리 떠요. 마우스를 올리면 잠시 멈추고, 누르면 바로 닫혀요. 고른 설정은 저장돼서 다음에 켤 때도 그대로예요."/>
            </StackPanel>
          </StackPanel>
        </Border>

        <DockPanel Margin="2,28,2,12">
          <TextBlock Text="예정된 알림" FontSize="20" FontWeight="Bold"/>
          <TextBlock x:Name="TxtNext" HorizontalAlignment="Right" VerticalAlignment="Bottom" Foreground="#4A5578" FontSize="13"/>
        </DockPanel>
        <StackPanel x:Name="List"/>

        <Border Background="#B3FFFFFF" CornerRadius="18" Padding="18,14" Margin="0,18,0,0">
          <StackPanel>
            <CheckBox x:Name="ChkStartup" Content="윈도우를 켤 때 자동으로 실행" FontSize="13" Foreground="#17203D"/>
            <DockPanel Margin="0,8,0,0">
              <Button x:Name="BtnCheck" DockPanel.Dock="Right" Style="{DynamicResource Link}" Content="업데이트 확인"/>
              <TextBlock x:Name="TxtVer" FontSize="12.5" Foreground="#4A5578" VerticalAlignment="Center"/>
            </DockPanel>
            <TextBlock Margin="0,4,0,0" FontSize="12.5" Foreground="#4A5578" TextWrapping="Wrap" Text="창을 닫아도 오른쪽 아래 트레이에서 계속 실행돼요. 완전히 끄려면 트레이의 토스터 아이콘을 오른쪽 클릭 → 종료."/>
          </StackPanel>
        </Border>
      </StackPanel>
    </ScrollViewer>
  </Grid>
</Window>
'@

# ---------- 토스트 (테마) ----------
function Bell([string]$c) { "<Viewbox Width=`"24`" Height=`"24`"><Canvas Width=`"24`" Height=`"24`"><Path Data=`"M6,16 L6,11 A6,6 0 0 1 18,11 L18,16 L19.5,18 L4.5,18 Z M10,20.5 A2,2 0 0 0 14,20.5`" Stroke=`"$c`" StrokeThickness=`"2`" StrokeLineJoin=`"Round`" StrokeStartLineCap=`"Round`" StrokeEndLineCap=`"Round`"/></Canvas></Viewbox>" }
$THEMES = @{
  A = @{ W = 560; Body = @"
<Border CornerRadius="40" Margin="-6" Background="#2EC8C2FF">
  <Border.Effect><DropShadowEffect BlurRadius="34" ShadowDepth="8" Opacity="0.55" Color="#5A5AB4"/></Border.Effect>
</Border>
<Border CornerRadius="34" BorderBrush="#D0FFFFFF" BorderThickness="1" Padding="12,12,26,12">
  <Border.Background><LinearGradientBrush StartPoint="0,0" EndPoint="1,0.5"><GradientStop Color="#CC8FCAF5" Offset="0"/><GradientStop Color="#CCC8C2FF" Offset="0.52"/><GradientStop Color="#D0F6B5D0" Offset="1"/></LinearGradientBrush></Border.Background>
  <DockPanel>
    <Border Width="44" Height="44" CornerRadius="22" Background="White">$(Bell '#17203D')</Border>
    <TextBlock FontFamily="Segoe UI" FontWeight="Bold" FontSize="20" Foreground="#17203D" Margin="14,0,0,0" VerticalAlignment="Center">{{TIME}}</TextBlock>
    <Border Width="1" Height="22" Background="#4017203D" Margin="14,0"/>
    <TextBlock FontSize="16" FontWeight="Bold" Foreground="#17203D" TextTrimming="CharacterEllipsis" VerticalAlignment="Center">{{MSG}}</TextBlock>
  </DockPanel>
</Border>
"@ }
  B = @{ W = 480; Body = @"
<Border CornerRadius="22" Background="#40A078FF">
  <Border.Effect><DropShadowEffect BlurRadius="44" ShadowDepth="0" Opacity="0.85" Color="#6E46E6"/></Border.Effect>
</Border>
<Border CornerRadius="22" BorderBrush="#38FFFFFF" BorderThickness="1" Padding="16">
  <Border.Background><LinearGradientBrush StartPoint="0,0" EndPoint="1,1"><GradientStop Color="#D2242C60" Offset="0"/><GradientStop Color="#D254266E" Offset="1"/></LinearGradientBrush></Border.Background>
  <DockPanel>
    <Border Width="48" Height="48" CornerRadius="15" Background="{DynamicResource Grad}">$(Bell '#17203D')</Border>
    <StackPanel Margin="14,0,0,0" VerticalAlignment="Center">
      <DockPanel>
        <TextBlock DockPanel.Dock="Right" FontFamily="Segoe UI" FontWeight="SemiBold" FontSize="14" Foreground="White">{{TIME}}</TextBlock>
        <TextBlock FontSize="13" Foreground="#D9D4F5">토스트 알림</TextBlock>
      </DockPanel>
      <TextBlock FontSize="17" FontWeight="Bold" Foreground="White" TextTrimming="CharacterEllipsis" Margin="0,2,0,0">{{MSG}}</TextBlock>
    </StackPanel>
  </DockPanel>
</Border>
"@ }
  C = @{ W = 700; Body = @"
<Border CornerRadius="20" Background="#40D4266C">
  <Border.Effect><DropShadowEffect BlurRadius="36" ShadowDepth="8" Opacity="0.6" Color="#D4266C"/></Border.Effect>
</Border>
<Border CornerRadius="20" BorderBrush="#4DFFFFFF" BorderThickness="1" Padding="16,14,20,14">
  <Border.Background><LinearGradientBrush StartPoint="0,0" EndPoint="1,0.3"><GradientStop Color="#E6E25034" Offset="0"/><GradientStop Color="#E6D4266C" Offset="0.55"/><GradientStop Color="#E08A2AD0" Offset="1"/></LinearGradientBrush></Border.Background>
  <DockPanel>
    <Border Width="48" Height="48" CornerRadius="24" Background="#38FFFFFF" BorderBrush="#73FFFFFF" BorderThickness="1">$(Bell 'White')</Border>
    <Border DockPanel.Dock="Right" Background="#33FFFFFF" CornerRadius="14" Padding="12,5" VerticalAlignment="Center"><TextBlock FontSize="13" FontWeight="Bold" Foreground="White">지금</TextBlock></Border>
    <TextBlock FontFamily="Segoe UI" FontWeight="Bold" FontSize="30" Foreground="White" Margin="16,0,16,0" VerticalAlignment="Center">{{TIME}}</TextBlock>
    <TextBlock FontSize="19" FontWeight="Bold" Foreground="White" TextTrimming="CharacterEllipsis" VerticalAlignment="Center" Margin="0,0,12,0">{{MSG}}</TextBlock>
  </DockPanel>
</Border>
"@ }
  D = @{ W = 420; Body = @"
<Border CornerRadius="24" Background="#332882BE">
  <Border.Effect><DropShadowEffect BlurRadius="34" ShadowDepth="8" Opacity="0.5" Color="#2882BE"/></Border.Effect>
</Border>
<Border CornerRadius="24" BorderBrush="#B3FFFFFF" BorderThickness="1" Padding="16">
  <Border.Background><LinearGradientBrush StartPoint="0,0" EndPoint="1,1"><GradientStop Color="#C77EE8D0" Offset="0"/><GradientStop Color="#C770B0FF" Offset="1"/></LinearGradientBrush></Border.Background>
  <DockPanel>
    <Border Width="78" Height="78" CornerRadius="18" Background="#99FFFFFF">
      <StackPanel VerticalAlignment="Center" HorizontalAlignment="Center">$(Bell '#0D2B3A')<TextBlock FontFamily="Segoe UI" FontWeight="Bold" FontSize="16" Foreground="#0D2B3A" HorizontalAlignment="Center" Margin="0,4,0,0">{{TIME}}</TextBlock></StackPanel>
    </Border>
    <StackPanel Margin="16,0,0,0" VerticalAlignment="Center">
      <TextBlock FontSize="13" FontWeight="Bold" Foreground="#164058">알림 시간이에요</TextBlock>
      <TextBlock FontSize="18" FontWeight="Bold" Foreground="#0D2B3A" TextWrapping="Wrap" Margin="0,4,0,0">{{MSG}}</TextBlock>
    </StackPanel>
  </DockPanel>
</Border>
"@ }
}
$toastShell = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
  WindowStyle="None" AllowsTransparency="True" Background="Transparent" Topmost="True" ShowInTaskbar="False" ShowActivated="False"
  ResizeMode="NoResize" Width="{{W}}" SizeToContent="Height" FontFamily="Pretendard, Malgun Gothic" Title="토스트 알림" Cursor="Hand">
  <Grid x:Name="Root" Margin="24,16,24,30" Opacity="0" RenderTransformOrigin="0.5,0.5">
    <Grid.RenderTransform><TransformGroup><ScaleTransform x:Name="Sc" ScaleX="1" ScaleY="1"/><TranslateTransform x:Name="Tr" Y="-34"/></TransformGroup></Grid.RenderTransform>
    {{BODY}}
  </Grid>
</Window>
'@

# ---------- 앱 / 아이콘 ----------
$app = New-Object System.Windows.Application
$app.ShutdownMode = [System.Windows.ShutdownMode]::OnExplicitShutdown
$app.Resources = [Windows.Markup.XamlReader]::Parse($resXaml)

function New-BellIcon {
  $bmp = New-Object System.Drawing.Bitmap 32, 32
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
  $br = New-Object System.Drawing.Drawing2D.LinearGradientBrush((New-Object System.Drawing.Point 0, 0), (New-Object System.Drawing.Point 32, 32), [System.Drawing.Color]::FromArgb(143, 202, 245), [System.Drawing.Color]::FromArgb(246, 181, 208))
  $g.FillEllipse($br, 0, 0, 31, 31)
  $nb = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(23, 32, 61))
  $g.FillEllipse($nb, 9, 7, 14, 14)
  $g.FillRectangle($nb, 9, 14, 14, 7)
  $g.FillRectangle($nb, 7, 20, 18, 3)
  $g.FillEllipse($nb, 13, 22, 6, 5)
  $g.Dispose()
  return [System.Drawing.Icon]::FromHandle($bmp.GetHicon())
}
# 토스터 팝 아이콘
$iconXaml = @'
<Viewbox xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation">
  <Canvas Width="120" Height="120">
    <Rectangle Canvas.Left="4" Canvas.Top="4" Width="112" Height="112" RadiusX="30" RadiusY="30" Stroke="#B3FFFFFF" StrokeThickness="1">
      <Rectangle.Fill><LinearGradientBrush StartPoint="0,0" EndPoint="1,1"><GradientStop Color="#8FCAF5" Offset="0"/><GradientStop Color="#C8C2FF" Offset="0.55"/><GradientStop Color="#F6B5D0" Offset="1"/></LinearGradientBrush></Rectangle.Fill>
    </Rectangle>
    <Path Data="M40,66 L40,46 C36,44 34,40 35,35 C36,27 44,23 52,26 C55,19 65,19 68,26 C76,23 84,27 85,35 C86,40 84,44 80,46 L80,66 Z" Fill="#E9A955" Stroke="#A8692A" StrokeThickness="3" StrokeLineJoin="Round"/>
    <Path Data="M46,66 L46,48 C43,46 42,43 42,40 C43,34 48,31 54,33 C57,28 63,28 66,33 C72,31 77,34 78,40 C78,43 77,46 74,48 L74,66 Z" Fill="#FBE0A8"/>
    <Ellipse Canvas.Left="51.2" Canvas.Top="41.4" Width="5.6" Height="7.2" Fill="#3A2A1E"/>
    <Ellipse Canvas.Left="63.2" Canvas.Top="41.4" Width="5.6" Height="7.2" Fill="#3A2A1E"/>
    <Path Data="M56.5,52 Q60,55.5 63.5,52" Stroke="#3A2A1E" StrokeThickness="2.4" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
    <Ellipse Canvas.Left="45.6" Canvas.Top="47.6" Width="6.8" Height="6.8" Fill="#CCF49AB2"/>
    <Ellipse Canvas.Left="67.6" Canvas.Top="47.6" Width="6.8" Height="6.8" Fill="#CCF49AB2"/>
    <Rectangle Canvas.Left="22" Canvas.Top="60" Width="76" Height="42" RadiusX="16" RadiusY="16" Fill="White" Stroke="#7D89A8" StrokeThickness="3"/>
    <Rectangle Canvas.Left="36" Canvas.Top="58" Width="48" Height="7" RadiusX="3.5" RadiusY="3.5" Fill="#56617F"/>
    <Rectangle Canvas.Left="97" Canvas.Top="72" Width="9" Height="6" RadiusX="3" RadiusY="3" Fill="#7D89A8"/>
    <Ellipse Canvas.Left="35" Canvas.Top="79" Width="6" Height="6" Fill="#F49AB2"/>
    <Ellipse Canvas.Left="79" Canvas.Top="79" Width="6" Height="6" Fill="#F49AB2"/>
    <Path Data="M30,40 L24,36 M28,50 L21,50 M90,40 L96,36 M92,50 L99,50" Stroke="White" StrokeThickness="3" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
  </Canvas>
</Viewbox>
'@
function New-AppImage([int]$size) {
  $v = [Windows.Markup.XamlReader]::Parse($iconXaml)
  $v.Width = $size; $v.Height = $size
  $v.Measure((New-Object System.Windows.Size($size, $size)))
  $v.Arrange((New-Object System.Windows.Rect(0, 0, $size, $size)))
  $v.UpdateLayout()
  $rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap($size, $size, 96, 96, [System.Windows.Media.PixelFormats]::Pbgra32)
  $rtb.Render($v); $rtb.Freeze()
  return $rtb
}
try {
  $script:winIcon = New-AppImage 256
  $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
  $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create((New-AppImage 32)))
  $ms = New-Object System.IO.MemoryStream; $enc.Save($ms); $ms.Position = 0
  $script:trayIcon = [System.Drawing.Icon]::FromHandle((New-Object System.Drawing.Bitmap($ms)).GetHicon())
} catch {
  $script:trayIcon = New-BellIcon
  $script:winIcon = [System.Windows.Interop.Imaging]::CreateBitmapSourceFromHIcon($script:trayIcon.Handle, [System.Windows.Int32Rect]::Empty, [System.Windows.Media.Imaging.BitmapSizeOptions]::FromEmptyOptions())
}

$main = [Windows.Markup.XamlReader]::Parse($mainXaml)
$main.Icon = $script:winIcon
$main.FindName('Logo').Source = $script:winIcon
$ui = @{}
foreach ($n in 'TxtTime','TxtMsg','B5','B15','B30','B60','ROnce','RDaily','RWeek','TxtErr','BtnAdd','ChkSound','BtnTest','TxtNext','List','ChkStartup','ThA','ThB','ThC','ThD','S2','S3','S5','FxSlide','FxBounce','FxShake','FxSparkle','FxPulse','FxPop','PopToggle','PopArrow','TxtPopSum','PopPanel','UpdBar','BtnUpd','TxtUpd','BtnCheck','TxtVer','D0','D1','D2','TxtDate','BtnCal','CalPop','Cal','LblDate') { $ui[$n] = $main.FindName($n) }

# ---------- 설정 ----------
$script:cfgf = Join-Path $script:dir 'settings.json'
$script:cfg = @{ theme = 'A'; secs = 3; sound = $false; fx = 'slide' }
try {
  if (Test-Path $script:cfgf) {
    $c = Get-Content $script:cfgf -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($c.theme -in 'A','B','C','D') { $script:cfg.theme = [string]$c.theme }
    if ([int]$c.secs -in 2,3,5) { $script:cfg.secs = [int]$c.secs }
    if ($null -ne $c.sound) { $script:cfg.sound = [bool]$c.sound }
    if ($c.fx -in 'slide','bounce','shake','sparkle','pulse','pop') { $script:cfg.fx = [string]$c.fx }
  }
} catch {}
function Save-Cfg { try { New-Item -ItemType Directory -Force -Path $script:dir | Out-Null; ConvertTo-Json -InputObject $script:cfg | Set-Content -Path $script:cfgf -Encoding UTF8 } catch {} }
$script:ready = $false
$ui.ChkSound.IsChecked = $script:cfg.sound
$ui['Th' + $script:cfg.theme].IsChecked = $true
$ui['S' + $script:cfg.secs].IsChecked = $true
$saveSnd = { $script:cfg.sound = [bool]$ui.ChkSound.IsChecked; Save-Cfg }
$ui.ChkSound.add_Checked($saveSnd); $ui.ChkSound.add_Unchecked($saveSnd)
foreach ($n in 'ThA','ThB','ThC','ThD') {
  $ui[$n].add_Checked({
    param($s, $e)
    $script:cfg.theme = [string]$s.Tag; Save-Cfg
    if ($script:ready) { Show-Toast '스트레칭하고 물 마시기' (Get-Date).ToString('HH:mm') }
  })
}
$FXN = @{ slide = 'FxSlide'; bounce = 'FxBounce'; shake = 'FxShake'; sparkle = 'FxSparkle'; pulse = 'FxPulse'; pop = 'FxPop' }
$ui[$FXN[$script:cfg.fx]].IsChecked = $true
foreach ($n in $FXN.Values) {
  $ui[$n].add_Checked({
    param($s, $e)
    $script:cfg.fx = [string]$s.Tag; Save-Cfg
    if ($script:ready) { Show-Toast '스트레칭하고 물 마시기' (Get-Date).ToString('HH:mm') }
  })
}
$TH_NAME = @{ A = 'A 오로라 캡슐'; B = 'B 나이트 글로우'; C = 'C 선셋 배너'; D = 'D 민트 글래스' }
$FX_NAME = @{ slide = '스르륵 내려오기'; bounce = '통통 튀기'; shake = '흔들기'; sparkle = '반짝이기'; pulse = '두근두근'; pop = '톡 커지기' }
function Update-PopSum { $ui.TxtPopSum.Text = "$($TH_NAME[$script:cfg.theme]) · $($FX_NAME[$script:cfg.fx]) · $($script:cfg.secs)초" }
$ui.PopToggle.add_Checked({ $ui.PopPanel.Visibility = 'Visible'; $ui.PopArrow.Text = '접기 ▴' })
$ui.PopToggle.add_Unchecked({ $ui.PopPanel.Visibility = 'Collapsed'; $ui.PopArrow.Text = '펼치기 ▾' })
foreach ($n in @('ThA','ThB','ThC','ThD','S2','S3','S5') + @($FXN.Values)) { $ui[$n].add_Checked({ Update-PopSum }) }
Update-PopSum
foreach ($n in 'S2','S3','S5') { $ui[$n].add_Checked({ param($s, $e) $script:cfg.secs = [int]$s.Tag; Save-Cfg }) }
function Play-Sound {
  if (-not $ui.ChkSound.IsChecked) { return }
  try {
    $wav = Join-Path $env:WINDIR 'Media\Windows Notify Calendar.wav'
    if (-not (Test-Path $wav)) { $wav = Join-Path $env:WINDIR 'Media\Windows Notify System Generic.wav' }
    if (Test-Path $wav) { (New-Object System.Media.SoundPlayer $wav).Play() } else { [System.Media.SystemSounds]::Asterisk.Play() }
  } catch {}
}

# ---------- 토스트 표시 ----------
function Layout-Toasts {
  $wa = [System.Windows.SystemParameters]::WorkArea
  $y = $wa.Top
  foreach ($t in @($script:toasts)) {
    $t.Left = $wa.Left + ($wa.Width - $t.Width) / 2
    $t.Top = $y
    $h = $t.ActualHeight; if ($h -lt 60) { $h = 130 }
    $y += $h - 36
  }
}
function Anim($el, $prop, [double]$from, [double]$to, [int]$ms) {
  $a = New-Object System.Windows.Media.Animation.DoubleAnimation($from, $to, (New-Object System.Windows.Duration([TimeSpan]::FromMilliseconds($ms))))
  $ease = New-Object System.Windows.Media.Animation.CubicEase; $ease.EasingMode = [System.Windows.Media.Animation.EasingMode]::EaseOut
  $a.EasingFunction = $ease
  $el.BeginAnimation($prop, $a)
  return $a
}
function KFT($el, $prop, $pairs) {
  $a = New-Object System.Windows.Media.Animation.DoubleAnimationUsingKeyFrames
  foreach ($p in $pairs) {
    $k = New-Object System.Windows.Media.Animation.SplineDoubleKeyFrame
    $k.Value = [double]$p[1]
    $k.KeyTime = [System.Windows.Media.Animation.KeyTime]::FromTimeSpan([TimeSpan]::FromMilliseconds([double]$p[0]))
    $k.KeySpline = New-Object System.Windows.Media.Animation.KeySpline(0.4, 0, 0.2, 1)
    [void]$a.KeyFrames.Add($k)
  }
  $el.BeginAnimation($prop, $a)
}
function Play-Entrance($w) {
  $root = $w.FindName('Root'); $tr = $w.FindName('Tr'); $sc = $w.FindName('Sc')
  $OP = [System.Windows.UIElement]::OpacityProperty
  $TY = [System.Windows.Media.TranslateTransform]::YProperty
  $TX = [System.Windows.Media.TranslateTransform]::XProperty
  $SX = [System.Windows.Media.ScaleTransform]::ScaleXProperty
  $SY = [System.Windows.Media.ScaleTransform]::ScaleYProperty
  switch ($script:cfg.fx) {
    'bounce' {
      [void](Anim $root $OP 0 1 200)
      $a = New-Object System.Windows.Media.Animation.DoubleAnimation(-70.0, 0.0, (New-Object System.Windows.Duration([TimeSpan]::FromMilliseconds(820))))
      $e = New-Object System.Windows.Media.Animation.BounceEase; $e.Bounces = 3; $e.Bounciness = 2.2; $e.EasingMode = [System.Windows.Media.Animation.EasingMode]::EaseOut
      $a.EasingFunction = $e; $tr.BeginAnimation($TY, $a)
    }
    'pop' {
      $tr.Y = 0
      [void](Anim $root $OP 0 1 160)
      foreach ($p in $SX, $SY) {
        $a = New-Object System.Windows.Media.Animation.DoubleAnimation(0.4, 1.0, (New-Object System.Windows.Duration([TimeSpan]::FromMilliseconds(520))))
        $e = New-Object System.Windows.Media.Animation.ElasticEase; $e.Oscillations = 1; $e.Springiness = 5; $e.EasingMode = [System.Windows.Media.Animation.EasingMode]::EaseOut
        $a.EasingFunction = $e; $sc.BeginAnimation($p, $a)
      }
    }
    'shake' {
      [void](Anim $root $OP 0 1 280)
      [void](Anim $tr $TY -34 0 360)
      KFT $tr $TX @(@(0, 0), @(380, 0), @(460, -16), @(540, 14), @(620, -11), @(700, 8), @(780, -4), @(860, 0), @(1200, 0), @(1280, -12), @(1360, 10), @(1440, -5), @(1520, 0))
    }
    'sparkle' {
      [void](Anim $tr $TY -34 0 360)
      KFT $root $OP @(@(0, 0), @(280, 1), @(460, 0.35), @(640, 1), @(820, 0.35), @(1000, 1), @(1180, 0.35), @(1360, 1))
      foreach ($p in $SX, $SY) { KFT $sc $p @(@(0, 1), @(280, 1), @(460, 1.03), @(640, 1), @(820, 1.03), @(1000, 1), @(1180, 1.03), @(1360, 1)) }
    }
    'pulse' {
      [void](Anim $root $OP 0 1 280)
      [void](Anim $tr $TY -34 0 360)
      foreach ($p in $SX, $SY) { KFT $sc $p @(@(0, 1), @(380, 1), @(560, 1.08), @(740, 1), @(920, 1.08), @(1100, 1), @(1280, 1.08), @(1460, 1)) }
    }
    default {
      [void](Anim $root $OP 0 1 280)
      [void](Anim $tr $TY -34 0 360)
    }
  }
}
function Dismiss-Toast($w) {
  if ($w.Uid -eq 'closing') { return }
  $w.Uid = 'closing'
  try { $w.Tag.Stop() } catch {}
  $root = $w.FindName('Root'); $tr = $w.FindName('Tr')
  $tr.BeginAnimation([System.Windows.Media.TranslateTransform]::XProperty, $null)
  [void](Anim $tr ([System.Windows.Media.TranslateTransform]::YProperty) 0 -34 260)
  $a = Anim $root ([System.Windows.UIElement]::OpacityProperty) 1 0 260
  $win = $w
  $a.add_Completed({ $win.Close() }.GetNewClosure())
}
function Show-Toast([string]$msg, [string]$time, [bool]$late = $false, [string]$theme = '') {
  if (-not $msg) { $msg = '알림 시간이에요' }
  if ($late) { $msg = '(놓친 알림) ' + $msg }
  if (-not $theme) { $theme = $script:cfg.theme }
  $th = $THEMES[$theme]; if (-not $th) { $th = $THEMES['A'] }
  $x = $toastShell.Replace('{{W}}', [string]$th.W).Replace('{{BODY}}', $th.Body).Replace('{{TIME}}', (Esc $time)).Replace('{{MSG}}', (Esc $msg))
  $w = [Windows.Markup.XamlReader]::Parse($x)
  $w.Icon = $script:winIcon
  $tm = New-Object System.Windows.Threading.DispatcherTimer
  $extra = $(if ($script:cfg.fx -in 'shake','sparkle','pulse') { 900 } elseif ($script:cfg.fx -eq 'bounce') { 600 } else { 320 })
  $tm.Interval = [TimeSpan]::FromMilliseconds([double]$script:cfg.secs * 1000 + $extra)
  $tm.Tag = $w
  $tm.add_Tick({ param($s, $e) $s.Stop(); Dismiss-Toast $s.Tag })
  $w.Tag = $tm
  $w.add_MouseEnter({ param($s, $e) if ($s.Uid -ne 'closing') { $s.Tag.Stop() } })
  $w.add_MouseLeave({ param($s, $e) if ($s.Uid -ne 'closing') { $s.Tag.Start() } })
  $w.add_MouseLeftButtonUp({ param($s, $e) Dismiss-Toast $s })
  $w.add_Closed({ param($s, $e) try { $s.Tag.Stop() } catch {}; [void]$script:toasts.Remove($s); Layout-Toasts })
  $w.add_SizeChanged({ Layout-Toasts })
  $w.add_Loaded({
    param($s, $e)
    Layout-Toasts
    Play-Entrance $s
    $s.Tag.Start()
  })
  [void]$script:toasts.Add($w)
  while ($script:toasts.Count -gt 3) { $old = $script:toasts[0]; [void]$script:toasts.Remove($old); $old.Close() }
  $wa = [System.Windows.SystemParameters]::WorkArea
  $w.Left = $wa.Left + ($wa.Width - $w.Width) / 2
  $w.Top = $wa.Top
  $w.Show()
  Play-Sound
}

# ---------- 알림 목록 ----------
function Add-Alarm([string]$time, [string]$msg, [string]$rep, $at = $null) {
  if (-not $at) { $at = NextAt $time $rep (Get-Date) }
  [void]$script:items.Add([pscustomobject]@{ id = [guid]::NewGuid().ToString('N').Substring(0, 8); time = $time; msg = $msg; rep = $rep; on = $true; at = ([datetime]$at).Ticks })
  Save-Items
  Render
}
function Render {
  $list = $ui.List
  $list.Children.Clear()
  $sorted = @($script:items | Sort-Object @{ e = { -not $_.on } }, @{ e = { $_.at } })
  if ($sorted.Count -eq 0) {
    $tb = New-Object System.Windows.Controls.TextBlock
    $tb.Text = '아직 알림이 없어요. 위에서 시각을 정하고 추가해 보세요.'
    $tb.Foreground = [System.Windows.Media.Brushes]::SlateGray
    $tb.Margin = '4,6,4,6'; $tb.TextWrapping = 'Wrap'
    [void]$list.Children.Add($tb)
  }
  foreach ($it in $sorted) {
    $op = $(if ($it.on) { '1' } else { '0.55' })
    $state = $(if ($it.on) { LeftText $it.at } else { '끝남' })
    $again = $(if ($it.on) { '' } else { '<Button x:Name="Again" Style="{DynamicResource Pill}" Content="다시" Height="36" Margin="0,0,6,0"/>' })
    $m = $(if ($it.msg) { $it.msg } else { '알림 시간이에요' })
    $atDt = New-Object DateTime ([long]$it.at)
    $parts = @()
    if ($it.rep -eq 'once') { $parts += (DayLabel $atDt) } elseif ($it.on) { $parts += ('다음 ' + (DayLabel $atDt)) }
    $parts += $REP[$it.rep]
    $dayTxt = ($parts -join ' · ')
    $rx = @"
<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
  Background="#D9FFFFFF" CornerRadius="18" Padding="16,12" Margin="0,0,0,8" BorderBrush="#F2FFFFFF" BorderThickness="1" Opacity="$op">
  <Grid>
    <Grid.ColumnDefinitions><ColumnDefinition Width="100"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
    <TextBlock FontSize="28" FontWeight="Light" VerticalAlignment="Center" Foreground="#17203D">$(Esc $it.time)</TextBlock>
    <StackPanel Grid.Column="1" VerticalAlignment="Center" Margin="0,0,10,0">
      <TextBlock FontSize="15" FontWeight="SemiBold" TextWrapping="Wrap" Foreground="#17203D">$(Esc $m)</TextBlock>
      <TextBlock FontSize="12.5" Foreground="#4A5578" Margin="0,2,0,0"><Run>$(Esc $dayTxt) · </Run><Run Foreground="#2F6FC4" FontWeight="Bold">$(Esc $state)</Run></TextBlock>
    </StackPanel>
    <StackPanel Grid.Column="2" Orientation="Horizontal" VerticalAlignment="Center">
      $again
      <Button x:Name="Del" Style="{DynamicResource Pill}" Content="삭제" Height="36"/>
    </StackPanel>
  </Grid>
</Border>
"@
    $row = [Windows.Markup.XamlReader]::Parse($rx)
    $del = $row.FindName('Del'); $del.Tag = $it.id
    $del.add_Click({ param($s, $e) $t = $script:items | Where-Object { $_.id -eq $s.Tag } | Select-Object -First 1; if ($t) { [void]$script:items.Remove($t); Save-Items; Render } })
    $ag = $row.FindName('Again')
    if ($ag) {
      $ag.Tag = $it.id
      $ag.add_Click({ param($s, $e) $t = $script:items | Where-Object { $_.id -eq $s.Tag } | Select-Object -First 1; if ($t) { $t.on = $true; $t.at = (NextAt $t.time $t.rep (Get-Date)).Ticks; Save-Items; Render } })
    }
    [void]$list.Children.Add($row)
  }
  $next = @($script:items | Where-Object { $_.on } | Sort-Object at) | Select-Object -First 1
  if ($next) {
    $ui.TxtNext.Text = "다음 $(DayLabel (New-Object DateTime ([long]$next.at))) $($next.time) · $(LeftText $next.at)"
    $tip = "토스트 알림 · 다음 $($next.time)"
  } else { $ui.TxtNext.Text = ''; $tip = '토스트 알림 · 예정 없음' }
  if ($script:tray) { $script:tray.Text = $tip.Substring(0, [Math]::Min(63, $tip.Length)) }
}

# ---------- 입력 이벤트 ----------
$t0 = (Get-Date).AddMinutes(15)
$ui.TxtTime.Text = $t0.ToString('HH:mm')
$script:selDate = $t0.Date
$script:syncDay = $false
function Set-Day([datetime]$d) {
  $script:selDate = $d.Date
  $diff = ($d.Date - (Get-Date).Date).Days
  $txt = $d.ToString('yyyy년 M월 d일 (ddd)', $KO)
  if ($diff -ge 0 -and $diff -le 2) { $txt += '  ·  ' + (@('오늘', '내일', '모레')[$diff]) }
  $ui.TxtDate.Text = $txt
  $script:syncDay = $true
  foreach ($k in 0, 1, 2) { $ui["D$k"].IsChecked = ($diff -eq $k) }
  $script:syncDay = $false
}
$ui.Cal.DisplayDateStart = (Get-Date).Date
$script:calSync = $false
$openCal = {
  $script:calSync = $true
  $ui.Cal.DisplayDateStart = (Get-Date).Date
  $ui.Cal.SelectedDate = $script:selDate; $ui.Cal.DisplayDate = $script:selDate
  $script:calSync = $false
  $ui.CalPop.IsOpen = $true
}
$ui.TxtDate.add_PreviewMouseLeftButtonDown({ param($s, $e) $e.Handled = $true; & $openCal })
$ui.BtnCal.add_Click($openCal)
$ui.Cal.add_SelectedDatesChanged({
  if ($script:calSync) { return }
  if ($ui.Cal.SelectedDate) { Set-Day ([datetime]$ui.Cal.SelectedDate); $ui.TxtErr.Visibility = 'Collapsed' }
  $ui.CalPop.IsOpen = $false
  [System.Windows.Input.Mouse]::Capture($null) | Out-Null
})
Set-Day $t0.Date
foreach ($p in @(@('B5', 5), @('B15', 15), @('B30', 30), @('B60', 60))) {
  $ui[$p[0]].Tag = $p[1]
  $ui[$p[0]].add_Click({ param($s, $e) $t = (Get-Date).AddMinutes([int]$s.Tag); $ui.TxtTime.Text = $t.ToString('HH:mm'); Set-Day $t.Date; $ui.TxtErr.Visibility = 'Collapsed' })
}
foreach ($n in 'D0', 'D1', 'D2') {
  $ui[$n].add_Checked({ param($s, $e) if (-not $script:syncDay) { Set-Day ((Get-Date).Date.AddDays([int]$s.Tag)); $ui.TxtErr.Visibility = 'Collapsed' } })
}
$setDateLbl = { $ui.LblDate.Text = $(if ($ui.ROnce.IsChecked) { '날짜' } else { '시작하는 날짜' }) }
$ui.ROnce.add_Checked($setDateLbl); $ui.RDaily.add_Checked($setDateLbl); $ui.RWeek.add_Checked($setDateLbl)
$ui.BtnAdd.add_Click({
  $t = $ui.TxtTime.Text.Trim()
  if ($t -match '^(\d{1,2})[:시 ]?(\d{2})$') {
    $h = [int]$Matches[1]; $mm = [int]$Matches[2]
    if ($h -le 23 -and $mm -le 59) {
      $time = '{0:00}:{1:00}' -f $h, $mm
      $rep = $(if ($ui.RDaily.IsChecked) { 'daily' } elseif ($ui.RWeek.IsChecked) { 'weekdays' } else { 'once' })
      $day = ([datetime]$script:selDate).Date
      if ($day -lt (Get-Date).Date) { $day = (Get-Date).Date }
      $now = Get-Date
      if ($rep -eq 'once') {
        $at = $day.AddHours($h).AddMinutes($mm)
        if ($at -le $now) {
          $ui.TxtErr.Text = '이미 지난 시각이에요. 날짜나 시각을 확인해 주세요.'
          $ui.TxtErr.Visibility = 'Visible'
          return
        }
      } else {
        $from = $(if ($day -gt $now.Date) { $day.AddTicks(-1) } else { $now })
        $at = NextAt $time $rep $from
      }
      Add-Alarm $time $ui.TxtMsg.Text.Trim() $rep $at
      $ui.TxtMsg.Text = ''; $ui.TxtErr.Visibility = 'Collapsed'
      return
    }
  }
  $ui.TxtErr.Text = '시각은 14:30 처럼 시:분 으로 적어 주세요.'
  $ui.TxtErr.Visibility = 'Visible'
})
$ui.TxtMsg.add_KeyDown({ param($s, $e) if ($e.Key -eq 'Return') { $ui.BtnAdd.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))) } })
$ui.BtnTest.add_Click({
  $m = $ui.TxtMsg.Text.Trim(); if (-not $m) { $m = '스트레칭하고 물 마시기' }
  Show-Toast $m (Get-Date).ToString('HH:mm')
})

# ---------- 자동 실행 ----------
$lnk = Join-Path ([Environment]::GetFolderPath('Startup')) 'ToastAlarm.lnk'
try {
  $oldLnk = Join-Path ([Environment]::GetFolderPath('Startup')) 'JettaeAlarm.lnk'
  if (Test-Path $oldLnk) { Remove-Item $oldLnk -Force; if ($env:JETTAE_PATH) { $script:moveStartup = $true } }
} catch {}
if (-not $env:JETTAE_PATH) { $ui.ChkStartup.IsEnabled = $false }
if ($script:moveStartup) {
  try { $sh = New-Object -ComObject WScript.Shell; $sc = $sh.CreateShortcut($lnk); $sc.TargetPath = $env:JETTAE_PATH; $sc.Arguments = '/tray'; $sc.WorkingDirectory = Split-Path $env:JETTAE_PATH; $sc.WindowStyle = 7; $sc.Save() } catch {}
}
$ui.ChkStartup.IsChecked = (Test-Path $lnk)
$ui.ChkStartup.add_Checked({
  try {
    $sh = New-Object -ComObject WScript.Shell
    $sc = $sh.CreateShortcut($lnk)
    $sc.TargetPath = $env:JETTAE_PATH
    $sc.Arguments = '/tray'
    $sc.WorkingDirectory = Split-Path $env:JETTAE_PATH
    $sc.WindowStyle = 7
    $sc.Save()
  } catch { $ui.ChkStartup.IsChecked = $false }
})
$ui.ChkStartup.add_Unchecked({ try { Remove-Item $lnk -Force -ErrorAction SilentlyContinue } catch {} })

# ---------- 트레이 ----------
$script:tray = New-Object System.Windows.Forms.NotifyIcon
$script:tray.Icon = $script:trayIcon
$script:tray.Text = '토스트 알림'
$menu = New-Object System.Windows.Forms.ContextMenuStrip
$miOpen = $menu.Items.Add('열기')
$miTest = $menu.Items.Add('지금 미리 띄워 보기')
[void]$menu.Items.Add('-')
$miQuit = $menu.Items.Add('종료')
$script:tray.ContextMenuStrip = $menu
$showMain = { $main.Show(); if ($main.WindowState -eq 'Minimized') { $main.WindowState = 'Normal' }; $main.Activate() | Out-Null }
$miOpen.add_Click($showMain)
$script:tray.add_DoubleClick($showMain)
$miTest.add_Click({ Show-Toast '스트레칭하고 물 마시기' (Get-Date).ToString('HH:mm') })
$miQuit.add_Click({
  $script:quitting = $true
  $timer.Stop()
  foreach ($t in @($script:toasts)) { $t.Close() }
  $script:tray.Visible = $false
  $script:tray.Dispose()
  $app.Shutdown()
})
$script:tray.Visible = $true

$main.add_Closing({
  param($s, $e)
  if (-not $script:quitting) {
    $e.Cancel = $true
    $s.Hide()
    if (-not $script:hintShown) {
      $script:hintShown = $true
      $script:tray.ShowBalloonTip(3000, '토스트 알림', '트레이에서 계속 실행 중이에요. 시간이 되면 화면 상단에 알려 드려요.', [System.Windows.Forms.ToolTipIcon]::None)
    }
  }
})

# ---------- 업데이트 ----------
$ui.TxtVer.Text = "버전 $APP_VERSION"
$script:newVer = $null
$script:skipAuto = $false
$script:updMark = Join-Path $script:dir 'updated.txt'
$script:justUpdated = $null
try {
  if (Test-Path $script:updMark) {
    $mv = (Get-Content $script:updMark -Raw).Trim()
    Remove-Item $script:updMark -Force
    if ([version]$APP_VERSION -ge [version]$mv) { $script:justUpdated = $APP_VERSION } else { $script:skipAuto = $true }
  }
} catch {}
function Get-Remote([string]$name) {
  $wc = New-Object System.Net.WebClient
  $wc.Headers['Cache-Control'] = 'no-cache'
  $wc.Encoding = [Text.Encoding]::UTF8
  return $wc.DownloadData("$UPD_BASE/$name" + '?t=' + [DateTime]::UtcNow.Ticks)
}
function Check-Update([bool]$manual = $false, [bool]$startup = $false) {
  try {
    $v = [Text.Encoding]::UTF8.GetString((Get-Remote 'version.txt')).Trim()
    if ([version]$v -gt [version]$APP_VERSION) {
      if ($startup -and $env:JETTAE_PATH -and -not $script:skipAuto) { Apply-Update $true; return }
      $first = ($script:newVer -ne $v)
      $script:newVer = $v
      $ui.TxtUpd.Text = "새 버전 $v 이 나왔어요"
      $ui.UpdBar.Visibility = 'Visible'
      $miUpd.Text = "업데이트하기 ($v)"; $miUpd.Visible = $true
      if ($first -or $manual) { $script:tray.ShowBalloonTip(4000, '토스트 알림', "새 버전 $v 이 나왔어요. 트레이 메뉴나 설정 창에서 업데이트할 수 있어요.", [System.Windows.Forms.ToolTipIcon]::None) }
    } elseif ($manual) {
      $script:tray.ShowBalloonTip(3000, '토스트 알림', "지금 최신 버전($APP_VERSION)을 쓰고 있어요.", [System.Windows.Forms.ToolTipIcon]::None)
    }
  } catch {
    if ($manual) { $script:tray.ShowBalloonTip(3000, '토스트 알림', '업데이트를 확인하지 못했어요. 인터넷 연결을 확인해 주세요.', [System.Windows.Forms.ToolTipIcon]::None) }
  }
}
function Apply-Update([bool]$silent = $false) {
  if (-not $env:JETTAE_PATH) { return }
  try {
    $ui.BtnUpd.IsEnabled = $false; $ui.TxtUpd.Text = '새 버전을 받는 중이에요…'
    $bytes = Get-Remote 'ToastAlarm.bat'
    $text = [Text.Encoding]::UTF8.GetString($bytes)
    if (-not $text.StartsWith('<# : batch') -or $text -notmatch "\`$APP_VERSION = '([0-9.]+)'") { throw 'bad file' }
    $fileVer = $Matches[1]
    if ([version]$fileVer -le [version]$APP_VERSION) { throw 'not newer' }
    try { New-Item -ItemType Directory -Force -Path $script:dir | Out-Null; Set-Content -Path $script:updMark -Value $fileVer -Encoding UTF8 } catch {}
    $bak = $env:JETTAE_PATH + '.bak'
    Copy-Item $env:JETTAE_PATH $bak -Force
    [IO.File]::WriteAllBytes($env:JETTAE_PATH, $bytes)
    $script:quitting = $true
    $timer.Stop(); $updTimer.Stop()
    foreach ($t in @($script:toasts)) { $t.Close() }
    $script:tray.Visible = $false; $script:tray.Dispose()
    try { $script:mtx.ReleaseMutex(); $script:mtx.Dispose() } catch {}
    if ($env:JETTAE_ARG) { Start-Process -FilePath $env:JETTAE_PATH -ArgumentList $env:JETTAE_ARG -WindowStyle Hidden }
    else { Start-Process -FilePath $env:JETTAE_PATH -WindowStyle Hidden }
    $app.Shutdown()
  } catch {
    if ($silent) { $script:skipAuto = $true; Check-Update; return }
    $ui.BtnUpd.IsEnabled = $true
    $ui.TxtUpd.Text = '업데이트하지 못했어요. 잠시 후 다시 눌러 주세요.'
  }
}
$ui.BtnUpd.add_Click({ Apply-Update })
$ui.BtnCheck.add_Click({ Check-Update $true })
if (-not $env:JETTAE_PATH) { $ui.BtnUpd.IsEnabled = $false }
$miUpd = New-Object System.Windows.Forms.ToolStripMenuItem('업데이트하기')
$miUpd.Visible = $false
$miUpd.add_Click({ Apply-Update })
$menu.Items.Insert(2, $miUpd)
$updTimer = New-Object System.Windows.Threading.DispatcherTimer
$updTimer.Interval = [TimeSpan]::FromSeconds(8)
$updTimer.add_Tick({
  param($s, $e)
  $s.Stop()
  Check-Update $false $true
})
$updTimer.Start()

# ---------- 타이머 ----------
$timer = New-Object System.Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromSeconds(1)
$timer.add_Tick({
  $now = Get-Date; $ch = $false
  foreach ($it in @($script:items)) {
    if ($it.on -and $it.at -le $now.Ticks) {
      $late = ($now.Ticks - $it.at) -gt [TimeSpan]::FromMinutes(2).Ticks
      Show-Toast $it.msg $it.time $late
      if ($it.rep -eq 'once') { $it.on = $false } else { $it.at = (NextAt $it.time $it.rep $now).Ticks }
      $ch = $true
    }
  }
  if ($ch) { Save-Items }
  if ($ch -or $now.Minute -ne $script:lastMin) { $script:lastMin = $now.Minute; Render }
})

Load-Items
Render
$script:ready = $true
if ($script:justUpdated) { Show-Toast "$($script:justUpdated) 버전으로 업데이트했어요" (Get-Date).ToString('HH:mm') }
$timer.Start()
if ($env:JETTAE_ARG -ne '/tray') { $main.Show() }
[void]$app.Run()
