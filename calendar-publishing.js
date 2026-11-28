// Owner-only publishing controls for existing FROG release and promotion drafts.
export async function setupPublishing(db,me,onChange){
 const root=document.getElementById('publishing');root.hidden=false;
 const $=id=>document.getElementById(id), tell=t=>$('publishStatus').textContent=t;
 const add=(el,tag,text)=>{const n=document.createElement(tag);n.textContent=text;el.append(n);return n};
 let targets=new Map();
 async function refresh(){
  const [r,p,j]=await Promise.all([
   db.from('frog_releases').select('id,title,description,listening_url,updated_at,is_published').eq('owner_id',me.id),
   db.from('frog_promos').select('owner_id,title,description,destination_url,updated_at,is_published').eq('owner_id',me.id),
   db.from('connect_calendar_publish_jobs').select('id,target_kind,target_id,publish_at,publish,status,result').eq('owner_id',me.id).order('publish_at',{ascending:true}).limit(100)
  ]);
  if(r.error||p.error||j.error)throw Error('Publishing scheduler unavailable. '+(r.error||p.error||j.error).message);
  targets=new Map();$('publishTarget').replaceChildren();
  const placeholder=add($('publishTarget'),'option','Choose a saved release or promotion');placeholder.value='';
  for(const [kind,rows] of [['release',r.data||[]],['promotion',p.data||[]]])for(const row of rows){const id=String(kind==='release'?row.id:row.owner_id),key=kind+':'+id;targets.set(key,{...row,kind,id});const o=add($('publishTarget'),'option',kind+' — '+row.title);o.value=key;o.disabled=!row.updated_at}
  $('publishPreview').textContent='';$('publishJobs').replaceChildren();
  for(const job of j.data||[]){const div=add($('publishJobs'),'div','');div.className='item';const t=targets.get(job.target_kind+':'+job.target_id);add(div,'strong',(job.publish?'Publish ':'Hide ')+(t?.title||job.target_kind));add(div,'p',new Date(job.publish_at).toLocaleString()+' · '+job.status+(job.result?' — '+job.result:''));if(job.status==='queued'){const b=add(div,'button','Cancel scheduled change');b.onclick=async()=>{if(!confirm('Cancel this scheduled change?'))return;const {data,error}=await db.from('connect_calendar_publish_jobs').delete().eq('owner_id',me.id).eq('id',job.id).eq('status','queued').select('id');if(error||!data?.length){tell(error?.message||'Change not cancelled; refresh.');return}await refresh();await onChange();tell('Schedule cancelled.')}}}
 }
 $('publishTarget').onchange=()=>{const t=targets.get($('publishTarget').value);$('publishPreview').textContent=t?[t.title,t.description,t.listening_url||t.destination_url,'Currently '+(t.is_published?'published':'private')].filter(Boolean).join(' · '):''};
 $('publishForm').onsubmit=async e=>{e.preventDefault();const t=targets.get($('publishTarget').value),date=new Date($('publishAt').value),publish=$('publishAction').value==='publish';if(!t||!Number.isFinite(date.getTime())||date<=new Date()){tell('Choose saved content and a future date and time.');return}if(!confirm((publish?'Publish ':'Hide ')+t.title+' on '+date.toLocaleString()+'? This schedules the saved version across its existing connected feeds.'))return;$('publishSave').disabled=true;try{const {data,error}=await db.from('connect_calendar_publish_jobs').insert({owner_id:me.id,target_kind:t.kind,target_id:t.id,expected_updated_at:t.updated_at,publish_at:date.toISOString(),publish}).select('id');if(error||!data?.length)throw Error(error?.message||'Schedule not saved');$('publishForm').reset();await refresh();await onChange();tell('Saved to publishing queue. Check status after the scheduled time.')}catch(e){tell(e.message)}finally{$('publishSave').disabled=false}};
 try{await refresh();tell('Choose existing saved content. Changes after scheduling require a new review.')}catch(e){tell(e.message);$('publishForm').hidden=true}
}
