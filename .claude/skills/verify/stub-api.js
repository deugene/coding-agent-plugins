// stub Anthropic API: first turn -> AskUserQuestion from the file the prompt names as Q:<path>, after a tool_result -> echo it
const http=require('http'),fs=require('fs');
http.createServer((q,r)=>{let b='';q.on('data',d=>b+=d);q.on('end',()=>{
 if(!q.url.startsWith('/v1/messages')||q.url.includes('count_tokens')){r.writeHead(200,{'content-type':'application/json'});return r.end('{"input_tokens":1}')}
 let j=JSON.parse(b||'{}'),tools=(j.tools||[]).map(t=>t.name),last=(j.messages||[]).at(-1),c=last&&last.content;
 let tr=Array.isArray(c)&&c.find(x=>x.type==='tool_result');
 let block, stop='end_turn';
 if(tr){fs.appendFileSync('/tmp/toolresults.log',JSON.stringify(tr,null,1)+'\n=====\n');block={type:'text',text:'STUB GOT RESULT'}}
 else if(tools.includes('AskUserQuestion')){block={type:'tool_use',id:'toolu_'+Date.now(),name:'AskUserQuestion',input:JSON.parse(fs.readFileSync((JSON.stringify(j.messages).match(/.*Q:([\w./-]+)/s)||[])[1]))};stop='tool_use'}
 else block={type:'text',text:'ok'};
 let msg={id:'msg_'+Date.now(),type:'message',role:'assistant',model:j.model,content:[],stop_reason:null,stop_sequence:null,usage:{input_tokens:1,output_tokens:1}};
 if(!j.stream){msg.content=[block];msg.stop_reason=stop;r.writeHead(200,{'content-type':'application/json'});return r.end(JSON.stringify(msg))}
 r.writeHead(200,{'content-type':'text/event-stream'});let s=(t,o)=>r.write(`event: ${t}\ndata: ${JSON.stringify({type:t,...o})}\n\n`);
 s('message_start',{message:msg});
 if(block.type==='text'){s('content_block_start',{index:0,content_block:{type:'text',text:''}});s('content_block_delta',{index:0,delta:{type:'text_delta',text:block.text}})}
 else{s('content_block_start',{index:0,content_block:{...block,input:{}}});s('content_block_delta',{index:0,delta:{type:'input_json_delta',partial_json:JSON.stringify(block.input)}})}
 s('content_block_stop',{index:0});s('message_delta',{delta:{stop_reason:stop,stop_sequence:null},usage:{output_tokens:1}});s('message_stop',{});r.end();
})}).listen(8099,'127.0.0.1'); // it returns any JSON file a request names: never on other interfaces
