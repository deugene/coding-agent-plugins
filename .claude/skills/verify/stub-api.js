// stub Anthropic API. The last message decides: Q:<path> -> AskUserQuestion with the JSON in that file, P:<path> -> that file as the plan and
// ExitPlanMode, B:<command> -> Bash, else text. What came since Claude's last answer is logged whole
const http=require('http'),fs=require('fs');
http.createServer((q,r)=>{let b='';q.on('data',d=>b+=d);q.on('end',()=>{
 if(!q.url.startsWith('/v1/messages')||q.url.includes('count_tokens')){r.writeHead(200,{'content-type':'application/json'});return r.end('{"input_tokens":1}')}
 let j=JSON.parse(b||'{}'),tools=(j.tools||[]).map(t=>t.name),all=JSON.stringify(j.messages||[]);
 let last=(j.messages||[]).findLast(m=>m.role==='user'),c=last&&last.content,text=typeof c==='string'?c:(c||[]).map(x=>x.text||'').join('\n');
 let tr=Array.isArray(c)&&c.some(x=>x.type==='tool_result'),main=tools.includes('AskUserQuestion')||tools.includes('ExitPlanMode');
 let use=(name,input)=>{block={type:'tool_use',id:'toolu_'+Date.now(),name,input};stop='tool_use'};
 let block={type:'text',text:tr?'STUB GOT RESULT':'ok'}, stop='end_turn', m;
 if(main||tr)fs.appendFileSync('/tmp/toolresults.log',JSON.stringify(j.messages.slice(j.messages.findLastIndex(m=>m.role==='assistant')+1),null,1)+'\n=====\n');
 if(main){
  if(m=text.match(/.*\bQ:([\w./-]+)/s))use('AskUserQuestion',JSON.parse(fs.readFileSync(m[1])));
  else if(m=text.match(/.*\bP:([\w./-]+)/s)){fs.writeFileSync(all.match(/.*?(\/[^"\\\s`]*\/plans\/[\w-]+\.md)/s)[1],fs.readFileSync(m[1]));use('ExitPlanMode',{})}
  else if(m=text.match(/.*\bB:([^\n]+)/s))use('Bash',{command:m[1],description:'stub'});
  else if(!tr&&(m=all.match(/.*\bQ:([\w./-]+)/s)))use('AskUserQuestion',JSON.parse(fs.readFileSync(m[1]))); // "ask again"
 }
 let msg={id:'msg_'+Date.now(),type:'message',role:'assistant',model:j.model,content:[],stop_reason:null,stop_sequence:null,usage:{input_tokens:1,output_tokens:1}};
 if(!j.stream){msg.content=[block];msg.stop_reason=stop;r.writeHead(200,{'content-type':'application/json'});return r.end(JSON.stringify(msg))}
 r.writeHead(200,{'content-type':'text/event-stream'});let s=(t,o)=>r.write(`event: ${t}\ndata: ${JSON.stringify({type:t,...o})}\n\n`);
 s('message_start',{message:msg});
 if(block.type==='text'){s('content_block_start',{index:0,content_block:{type:'text',text:''}});s('content_block_delta',{index:0,delta:{type:'text_delta',text:block.text}})}
 else{s('content_block_start',{index:0,content_block:{...block,input:{}}});s('content_block_delta',{index:0,delta:{type:'input_json_delta',partial_json:JSON.stringify(block.input)}})}
 s('content_block_stop',{index:0});s('message_delta',{delta:{stop_reason:stop,stop_sequence:null},usage:{output_tokens:1}});s('message_stop',{});r.end();
})}).listen(8099,'127.0.0.1'); // it returns any JSON file a request names: never on other interfaces
