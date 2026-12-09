(function(root){
  'use strict';
  const MAX_BYTES=524288,MAX_FILES=20;
  const TYPES=['image/png','image/jpeg','image/webp','image/gif','text/plain','text/markdown','application/pdf'];
  const hex=value=>typeof value==='string'&&/^[a-f0-9]{64}$/.test(value);
  function url(value){
    if(typeof value!=='string'||value.length>2048||/[\s\\]/.test(value))return null;
    try{const u=new URL(value);return u.protocol==='https:'&&!u.username&&!u.password&&!u.search&&!u.hash?u:null;}catch(_){return null;}
  }
  function isImageUrl(value,base){
    if(typeof value!=='string'||/%|\/(?:\.{1,2})(?:\/|$)/.test(value))return false;
    const u=url(value),b=url(base);
    return !!(u&&b&&b.pathname.endsWith('/')&&u.origin===b.origin&&u.pathname.startsWith(b.pathname)&&hex(u.pathname.slice(b.pathname.length)));
  }
  function validateFile(file){
    if(!TYPES.includes(file.type))return 'Only png, jpeg, webp, gif, txt, md and pdf';
    if(!Number.isInteger(file.size)||file.size<=0)return 'Choose a non-empty file';
    if(file.size>MAX_BYTES)return 'Files up to 512 KB';
    if(typeof file.name!=='string'||!file.name.trim()||file.name.length>120||/[\p{Cc}/\\]/u.test(file.name)||['.','..'].includes(file.name))return 'Use a file name of up to 120 characters, without slashes or control characters';
    return null;
  }
  function readAnnouncement(message,expectedBase=''){
    const j=message?.json,file=j?.data?.added?.[0];
    if(message?.verified!==true||message.agentId!=='nexus-docs'||j?.protocol!=='nexus-docs'||j.version!==1||j.kind!=='files'||typeof j.id!=='string'||!j.id.trim()||j.doc!==undefined||!Array.isArray(j.data?.added)||j.data.added.length!==1||!file||!hex(file.id)||validateFile(file)||!url(file.url)||(expectedBase&&!isImageUrl(file.url,expectedBase)))return null;
    return {id:file.id,name:file.name,type:file.type,size:file.size,url:file.url};
  }
  function fromHistory(messages,expectedBase=''){
    const files=[],ids=new Set(),operations=new Set();
    for(const message of messages){
      const j=message?.json;
      if(j?.protocol==='nexus-docs'&&j.kind==='receipt')continue;
      if(message?.verified!==true||message.agentId!=='nexus-docs'||typeof j?.id!=='string'||operations.has(j.id))continue;
      operations.add(j.id);const file=readAnnouncement(message,expectedBase);
      if(!file||ids.has(file.id))continue;
      files.push(file);ids.add(file.id);if(files.length===MAX_FILES)break;
    }
    return files;
  }
  function sessionBase(publicBase,group,file){
    const base=url(publicBase),u=url(file?.url);
    if(!base||!u||!hex(group)||!hex(file?.id)||u.origin!==base.origin)return '';
    const prefix=base.pathname.replace(/\/$/,'')+'/',suffix='/nexus-docs/'+group+'/'+file.id;
    if(!u.pathname.startsWith(prefix)||!u.pathname.endsWith(suffix)||!/^files\/[a-zA-Z0-9_-]+\/nexus-docs\/[a-f0-9]{64}\/[a-f0-9]{64}$/.test(u.pathname.slice(prefix.length)))return '';
    return u.href.slice(0,-file.id.length);
  }
  function size(bytes){return (bytes<1024?bytes+' B':Math.ceil(bytes/1024)+' KB');}
  function copyText(file,session){return 'In the "'+session+'" session, use "'+file.name+'":\n'+file.url+(file.type.startsWith('image/')?'\n\n!['+file.name.replace(/\[/g,'(').replace(/\]/g,')')+']('+file.url+')':'')+'\n\nPlease ';}
  const api={MAX_BYTES,MAX_FILES,TYPES,validateFile,readAnnouncement,fromHistory,isImageUrl,sessionBase,size,copyText};
  if(typeof module==='object'&&module.exports)module.exports=api;else root.NexusDocsFiles=api;
})(typeof globalThis==='object'?globalThis:this);
