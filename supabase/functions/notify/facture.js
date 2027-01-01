// Facture Ritoova en PDF, sans bibliothèque. Utilisée par le site (bouton « Facture PDF ») et par la fonction serveur qui envoie les e-mails.
const W1252={"€":128,"‚":130,"„":132,"…":133,"‘":145,"’":146,"“":147,"”":148,"•":149,"–":150,"—":151,"œ":156,"Œ":140,"Š":138,"š":154,"Ž":142,"ž":158,"Ÿ":159};
const enc=s=>String(s??"").replace(/→/g,">").replace(/−/g,"-").replace(/[\u202f\u00a0]/g," ").normalize("NFC").split("").map(c=>{ const n=W1252[c]??c.charCodeAt(0); return n<256?n:63; });
const lit=s=>"("+enc(s).map(n=>n===40||n===41||n===92?"\\"+String.fromCharCode(n):n<32||n>126?"\\"+n.toString(8).padStart(3,"0"):String.fromCharCode(n)).join("")+")";
const AW={" ":278,",":278,".":278,":":278,"-":333,"€":556,"(":333,")":333,"/":278}; const wd=(s,z,b)=>[...String(s)].reduce((n,c)=>n+(AW[c]??(/[0-9]/.test(c)?556:/[ijl']/.test(c)?222+(b?56:0):/[mwMW%]/.test(c)?840:/[A-Z]/.test(c)?690:/[frt]/.test(c)?300:545)),0)*z/1000;
const cut=(s,z,max)=>{ s=String(s??""); while(s.length>4&&wd(s,z)>max) s=s.slice(0,-2).trimEnd()+"…"; return s; };
const TX={fr:{inv:"FACTURE",no:"Numéro",date:"Date",by:"Émise par",to:"Client",trip:"Trajet",when:"Prise en charge",cls:"Classe",drv:"Chauffeur",desc:"Détail",amt:"Montant",tot:"Total à payer",paid:"Payé",tip:"Pourboire (remis au chauffeur)",stop:"Arrêt",vat:"TVA",ent:"N° d'entreprise",ex:"Régime particulier de franchise des petites entreprises – TVA non applicable.",inc:"dont TVA",test:"DOCUMENT DE TEST – sans valeur comptable",cancel:"Frais d'annulation",ty:"Merci d'avoir voyagé avec Ritoova."},
 nl:{inv:"FACTUUR",no:"Nummer",date:"Datum",by:"Uitgereikt door",to:"Klant",trip:"Rit",when:"Ophalen",cls:"Klasse",drv:"Chauffeur",desc:"Detail",amt:"Bedrag",tot:"Totaal te betalen",paid:"Betaald",tip:"Fooi (voor de chauffeur)",stop:"Tussenstop",vat:"Btw",ent:"Ondernemingsnr.",ex:"Bijzondere vrijstellingsregeling kleine ondernemingen – btw niet toepasselijk.",inc:"waarvan btw",test:"TESTDOCUMENT – zonder boekhoudkundige waarde",cancel:"Annuleringskosten",ty:"Bedankt om met Ritoova te rijden."},
 en:{inv:"INVOICE",no:"Number",date:"Date",by:"Issued by",to:"Customer",trip:"Trip",when:"Pickup",cls:"Class",drv:"Driver",desc:"Details",amt:"Amount",tot:"Total",paid:"Paid",tip:"Tip (given to the driver)",stop:"Stop",vat:"VAT",ent:"Company no.",ex:"Special exemption scheme for small enterprises – VAT not applicable.",inc:"incl. VAT",test:"TEST DOCUMENT – no accounting value",cancel:"Cancellation fee",ty:"Thank you for riding with Ritoova."}};
export function invoicePDF({biz,ride,client={},lang="fr",test=false,cats={business:"Business",prestige:"Prestige",van:"Van VIP"}}){
  const L=TX[lang]||TX.en, loc={fr:"fr-BE",nl:"nl-BE"}[lang]||"en-GB", eur=n=>(Math.round(n*100)/100).toLocaleString("fr-BE",{minimumFractionDigits:2,maximumFractionDigits:2})+" €", fee=ride.status==="cancelled"?+ride.cancelFee||0:0;
  const dt=(ms,t)=>new Date(ms).toLocaleString(loc,{timeZone:"Europe/Brussels",day:"2-digit",month:"2-digit",year:"numeric",...(t?{hour:"2-digit",minute:"2-digit"}:{})});
  let o=""; const T=(x,y,s,z=10,b=false,c="0.08 0.13 0.24",r=false)=>{ if(r) x-=wd(s,z,b); o+=`BT ${c} rg /${b?"B":"F"} ${z} Tf ${x.toFixed(1)} ${y.toFixed(1)} Td ${lit(s)} Tj ET\n`; }, G="0.42 0.45 0.53", LN=(y,c="0.89 0.9 0.93")=>{ o+=`${c} RG 0.8 w 48 ${y} m 547 ${y} l S\n`; };
  o+="0.08 0.13 0.24 rg 0 752 595 90 re f\n0.95 0.66 0 rg 0 748 595 4 re f\n"; T(48,786,"Rit",30,true,"1 1 1"); T(88,786,"oo",30,true,"0.95 0.66 0"); T(124.6,786,"va",30,true,"1 1 1");
  T(547,800,L.inv,20,true,"1 1 1",true); T(547,780,`${L.no} ${ride.invoice||ride.id}`,11,false,"0.85 0.88 0.94",true);
  let y=716; if(test){ o+=`1 0.95 0.8 rg 48 ${y-6} 499 20 re f\n`; T(56,y,L.test,9.5,true,"0.6 0.38 0"); y-=32; }
  T(48,y,L.by,9,false,G); T(310,y,L.to,9,false,G); let a=y-16, b=y-16;
  [[biz.name,true],[biz.trade&&biz.trade!==biz.name?biz.trade:"",false],...String(biz.addr||"").split("\n").map(x=>[x]),[`${L.ent} ${biz.bce}`],[biz.vat?`${L.vat} ${biz.vat}`:""],[biz.mail]].forEach(([s,bo])=>{ if(s){ T(48,a,cut(s,10,240),bo?11:10,!!bo); a-=14; } });
  [[client.company||client.name,true],[client.company?client.name:""],...String(client.address||"").split("\n").map(x=>[x]),[client.vat?`${L.vat} ${client.vat}`:""],[client.email]].forEach(([s,bo])=>{ if(s){ T(310,b,cut(s,10,235),bo?11:10,!!bo); b-=14; } });
  y=Math.min(a,b)-14; LN(y); y-=20;
  const info=[[L.date,dt(ride.doneAt||ride.created)],[L.trip,ride.type==="tour"?`${ride.from.name} (tour 2 h)`:`${ride.from.name} → ${ride.to.name}`],ride.stop&&[L.stop,ride.stop.name],[L.when,dt(ride.whenAt||ride.created,true)],[L.cls,cats[ride.cat]||ride.cat],ride.drv&&[L.drv,`${ride.drv.name} · ${ride.drv.plate}`]].filter(Boolean);
  info.forEach(([k,v])=>{ T(48,y,k,10,false,G); T(150,y,cut(v,10,390),10); y-=16; });
  y-=8; o+=`0.95 0.96 0.98 rg 48 ${y-6} 499 20 re f\n`; T(56,y,L.desc,9,true,G); T(539,y,L.amt,9,true,G,true); y-=22;
  const rows=fee?[[L.cancel,fee]]:ride.q.lines.map(l=>[l[0],l[1]]), tot=fee||ride.q.total;
  rows.forEach(([k,v])=>{ T(56,y,cut(k,10,380),10); T(539,y,eur(v),10,false,undefined,true); y-=8; LN(y); y-=15; });
  y-=6; T(56,y,L.tot,13,true); T(539,y,eur(tot),15,true,undefined,true); y-=18;
  if(biz.vatExempt) T(56,y,L.ex,9,false,G); else T(56,y,`${L.inc} ${biz.vatRate||6} % : ${eur(tot-tot/(1+(biz.vatRate||6)/100))}`,9,false,G); y-=18;
  T(56,y,`${L.paid} : ${ride.payMethod||"-"}`,10,false,G); y-=15; if(+ride.tip&&!fee){ T(56,y,`${L.tip} : ${eur(+ride.tip)}`,10,false,G); y-=15; }
  LN(70); T(48,54,L.ty,9,false,G); T(547,54,`${biz.trade||biz.name} · ${biz.bce}`,9,false,G,true);
  const objs=["<< /Type /Catalog /Pages 2 0 R >>","<< /Type /Pages /Kids [3 0 R] /Count 1 >>","<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F 4 0 R /B 5 0 R >> >> /Contents 6 0 R >>",
    "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>","<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold /Encoding /WinAnsiEncoding >>",`<< /Length ${o.length} >>\nstream\n${o}endstream`,`<< /Title ${lit(L.inv+" "+(ride.invoice||ride.id))} /Producer (Ritoova) >>`];
  let pdf="%PDF-1.4\n"; const off=[]; objs.forEach((x,i)=>{ off.push(pdf.length); pdf+=`${i+1} 0 obj\n${x}\nendobj\n`; }); const xr=pdf.length;
  pdf+=`xref\n0 ${objs.length+1}\n0000000000 65535 f \n${off.map(n=>String(n).padStart(10,"0")+" 00000 n \n").join("")}trailer\n<< /Size ${objs.length+1} /Root 1 0 R /Info 7 0 R >>\nstartxref\n${xr}\n%%EOF`;
  return Uint8Array.from(pdf,c=>c.charCodeAt(0));
}
