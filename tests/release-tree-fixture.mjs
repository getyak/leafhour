import {spawnSync} from 'node:child_process';
import {mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import path from 'node:path';

// Git itself writes/sorts the test trees, independently of the verifier.
export function releaseTreeFixture() {
  const root=mkdtempSync(path.join(tmpdir(),'leafhour-release-tree-'));
  const git=(args,input)=>{
    const result=spawnSync('git',args,{cwd:root,input,encoding:'utf8'});
    if(result.status!==0)throw Error(result.stderr);
    return result.stdout.trim();
  };
  git(['init','--bare','--quiet']);
  const tree=files=>{
    const directories=new Map([['',[]]]),rows=[];
    for(const file of files) {
      const parts=file.path.split('/');
      for(let end=1;end<parts.length;end++)directories.set(parts.slice(0,end).join('/'),[]);
      rows.push({mode:'100644',type:'blob',sha:'2'.repeat(40),...file});
    }
    const add=entry=>{
      const slash=entry.path.lastIndexOf('/'),parent=slash<0?'':entry.path.slice(0,slash);
      directories.get(parent).push({...entry,name:entry.path.slice(slash+1)});
    };
    for(const row of rows)add(row);
    for(const directory of [...directories.keys()].sort((a,b)=>b.length-a.length)) {
      const input=Buffer.from(directories.get(directory).map(r=>`${r.mode} ${r.type} ${r.sha}\t${r.name}\0`).join(''));
      const sha=git(['mktree','--missing','-z'],input);
      if(directory){const row={path:directory,mode:'040000',type:'tree',sha};rows.push(row);add(row);}
      else return {sha,truncated:false,tree:rows};
    }
  };
  return {tree,dispose:()=>rmSync(root,{recursive:true,force:true})};
}
