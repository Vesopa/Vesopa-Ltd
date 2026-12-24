const {sanitiseHtml}=require('C:/Users/Pontardawe/develop/Vesopa-Ltd/vesopa_web/src/admin/sanitise.js');
const fs=require('fs');const P=JSON.parse(fs.readFileSync(__dirname+'/posts.json','utf8'));
for(const p of P){const o=sanitiseHtml(p.body);const n=(s,r)=>(s.match(r)||[]).length;console.log(p.slug,n(p.body,/<[a-z]/g)===n(o,/<[a-z]/g)?'ok':'LOST TAGS',n(o,/href=/g),n(o,/<img/g));p.html=o}
fs.writeFileSync(__dirname+'/preview.json',JSON.stringify(P));
