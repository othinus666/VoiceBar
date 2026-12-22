import zipfile, pathlib
pathlib.Path("dist").mkdir(exist_ok=True)
root = pathlib.Path(__file__).parent
with zipfile.ZipFile('dist/voicebar-tasks-1.0.0.vsix','w',zipfile.ZIP_DEFLATED) as z:
    for name in ['package.json','extension.js']:
        z.write(root/name,'extension/'+name)
    z.writestr('[Content_Types].xml','''<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="json" ContentType="application/json"/><Default Extension="js" ContentType="application/javascript"/><Default Extension="vsixmanifest" ContentType="text/xml"/></Types>''')
    z.writestr('extension.vsixmanifest','''<PackageManifest Version="2.0.0" xmlns="http://schemas.microsoft.com/developer/vsx-schema/2011">
<Metadata><Identity Language="zh-CN" Id="voicebar-tasks" Version="1.0.0" Publisher="local-voicebar"/>
<DisplayName>VoiceBar · 任务失败提示</DisplayName><Description>VS Code 任务失败提示</Description>
<Properties><Property Id="Microsoft.VisualStudio.Code.Engine" Value="^1.85.0"/><Property Id="Microsoft.VisualStudio.Code.ExtensionKind" Value="ui"/></Properties>
</Metadata><Installation><InstallationTarget Id="Microsoft.VisualStudio.Code"/></Installation>
<Dependencies/><Assets><Asset Type="Microsoft.VisualStudio.Code.Manifest" Path="extension/package.json" Addressable="true"/></Assets></PackageManifest>''')
