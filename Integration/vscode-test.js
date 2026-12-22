const vscode = require('vscode');
const fs = require('node:fs');
const path = require('node:path');
const log = text => fs.appendFileSync(path.join(__dirname,'../build/vscode-smoke.txt'), text+'\n');
async function run() {
  const plugin = vscode.extensions.getExtension('local-voicebar.voicebar-tasks');
  if (!plugin) throw Error('Extension not found');
  await plugin.activate();
  log('extension activated');
  for (const name of ['true','false']) {
    const task = new vscode.Task({type:'process',task:name},vscode.workspace.workspaceFolders?.[0] || vscode.TaskScope.Global,'VoiceBar '+name,'VoiceBar',new vscode.ProcessExecution('/usr/bin/'+name));
    const ended = new Promise(resolve => {
      const listener = vscode.tasks.onDidEndTaskProcess(e => {
        listener.dispose(); resolve(e.exitCode);
      });
    });
    task.presentationOptions = { reveal: vscode.TaskRevealKind.Never, focus:false, close:true };
    log('starting '+name);
    await vscode.tasks.executeTask(task);
    log('started '+name);
    log(name+' exit='+await Promise.race([ended,new Promise(resolve=>setTimeout(()=>resolve('timeout'),6000))]));
    await new Promise(resolve=>setTimeout(resolve,1900));
  }
}
module.exports = {run};
