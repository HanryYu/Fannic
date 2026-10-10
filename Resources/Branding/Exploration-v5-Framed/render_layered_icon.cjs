// Editable, layered SVG masters. Raster exports are rendered from these exact SVGs.
// Usage: NODE_PATH=<directory containing sharp> node script/render_layered_icon.cjs
const fs = require('node:fs/promises');
const path = require('node:path');
const sharp = require('sharp');
const out = path.resolve(__dirname, '../Resources/Branding');

const themes = {
  Default: {faceTop:'#32CFFF',faceBottom:'#0561EB',rimTop:'#D6F4FF',rimBottom:'#385DA0',wellTop:'#0E4D91',wellBottom:'#369FED',grid:'#E2F9FF'},
  Dark: {faceTop:'#234E7F',faceBottom:'#07172F',rimTop:'#9CB8D4',rimBottom:'#213856',wellTop:'#020C1B',wellBottom:'#163B60',grid:'#A4D7FF'},
  Light: {faceTop:'#F4FCFF',faceBottom:'#B6D4E7',rimTop:'#FFFFFF',rimBottom:'#64879F',wellTop:'#386F99',wellBottom:'#8EBACD',grid:'#668EA6'},
};

function artwork(t) {
  const blade = 'M -40 -50 C -100 -150 -270 -150 -200 -240 C -180 -300 -160 -320 -110 -320 C -30 -330 60 -330 80 -280 C 120 -220 100 -150 50 -50 Z';
  const defs = `<defs>
    <linearGradient id="metal" x1="0" y1="0" x2=".65" y2="1"><stop stop-color="#EAF8FF"/><stop offset=".035" stop-color="#4E7191"/><stop offset=".12" stop-color="#243C61"/><stop offset=".65" stop-color="#0D203E"/><stop offset=".96" stop-color="#030E23"/><stop offset="1" stop-color="#5E7898"/></linearGradient>
    <linearGradient id="enamel" x1=".12" y1="0" x2=".82" y2="1"><stop stop-color="${t.faceTop}"/><stop offset=".47" stop-color="${t.faceBottom}"/><stop offset="1" stop-color="${t.faceBottom}"/></linearGradient>
    <linearGradient id="rim" x1=".1" y1="0" x2=".9" y2="1"><stop stop-color="${t.rimTop}"/><stop offset=".3" stop-color="#C2E3F5"/><stop offset=".52" stop-color="#547FAD"/><stop offset=".76" stop-color="${t.rimBottom}"/><stop offset="1" stop-color="#BCEBFF"/></linearGradient>
    <radialGradient id="well" cx=".66" cy=".79" r=".92"><stop stop-color="${t.wellBottom}"/><stop offset=".65" stop-color="${t.wellTop}"/><stop offset="1" stop-color="#061B35"/></radialGradient>
    <linearGradient id="bladeSide" x1="0" y1="0" x2=".8" y2="1"><stop stop-color="#A9D7F2"/><stop offset=".5" stop-color="#5A9ACC"/><stop offset=".83" stop-color="#3377AB"/><stop offset="1" stop-color="#B5E8FA"/></linearGradient>
    <linearGradient id="porcelain" x1=".14" y1=".1" x2=".92" y2=".95"><stop stop-color="#FFFFFF"/><stop offset=".31" stop-color="#F4FDFF"/><stop offset=".55" stop-color="#DAF0FA"/><stop offset=".73" stop-color="#B0D1E5"/><stop offset=".86" stop-color="#7FB0CD"/><stop offset="1" stop-color="#D9F5FF"/></linearGradient>
    <linearGradient id="bladeCrown" x1=".1" y1=".18" x2=".88" y2=".91"><stop stop-color="#FFFFFF"/><stop offset=".48" stop-color="#EEF9FF"/><stop offset="1" stop-color="#A1CCDF"/></linearGradient>
    <linearGradient id="bladeEdge" x1="0" y1="0" x2="1" y2="1"><stop stop-color="#FFFFFF"/><stop offset=".35" stop-color="#F0FFFF"/><stop offset=".7" stop-color="#7CB5D3"/><stop offset="1" stop-color="#C6EFFF"/></linearGradient>
    <linearGradient id="ridge" x1="0" y1="0" x2=".9" y2="1"><stop stop-color="#FFFFFF" stop-opacity=".9"/><stop offset=".5" stop-color="#FFFFFF" stop-opacity=".35"/><stop offset="1" stop-color="#FFFFFF" stop-opacity="0"/></linearGradient>
    <linearGradient id="hubRing" x1="0" y1="0" x2=".9" y2="1"><stop stop-color="#F4FCFF"/><stop offset=".25" stop-color="#9DB6C8"/><stop offset=".55" stop-color="#40566E"/><stop offset=".8" stop-color="#D3E4ED"/><stop offset="1" stop-color="#53718A"/></linearGradient>
    <radialGradient id="hubFace" cx=".32" cy=".24" r=".85"><stop stop-color="#FFFFFF"/><stop offset=".42" stop-color="#E6F0F6"/><stop offset=".74" stop-color="#B9CEDB"/><stop offset="1" stop-color="#799AB2"/></radialGradient>
    <linearGradient id="glassSheen" x1="0" y1="0" x2=".45" y2="1"><stop stop-color="#FFFFFF" stop-opacity=".46"/><stop offset=".35" stop-color="#FFFFFF" stop-opacity=".05"/><stop offset="1" stop-color="#FFFFFF" stop-opacity="0"/></linearGradient>
    <filter id="bodyShadow" x="-15%" y="-15%" width="130%" height="135%" color-interpolation-filters="sRGB"><feDropShadow dx="0" dy="9" stdDeviation="9" flood-color="#071B3C" flood-opacity=".28"/></filter>
    <filter id="rotorShadow" x="-25%" y="-25%" width="150%" height="155%" color-interpolation-filters="sRGB"><feDropShadow dx="0" dy="16" stdDeviation="12" flood-color="#011024" flood-opacity=".65"/></filter>
    <filter id="hubShadow" x="-40%" y="-40%" width="180%" height="190%" color-interpolation-filters="sRGB"><feDropShadow dx="0" dy="7" stdDeviation="5" flood-color="#112A40" flood-opacity=".6"/></filter>
    <clipPath id="panelClip"><rect x="61" y="55" width="902" height="902" rx="199"/></clipPath>
    <path id="blade" d="${blade}"/>
  </defs>`;
  const blades = (content, offset = 0) => [0,90,180,270].map(a=>`<g transform="translate(512 ${512+offset}) rotate(${a}) scale(1.12)">${content}</g>`).join('');
  const grid = Array.from({length:9},(_,i)=>120+i*98).map(v=>`<path d="M ${v} 55 V 957 M 61 ${v} H 963"/>`).join('');
  const screws = [[116,112],[908,112],[116,904],[908,904]].map(([x,y])=>`<g transform="translate(${x} ${y})"><circle r="15" fill="#052451" opacity=".48"/><circle cy="-1" r="11" fill="url(#hubRing)"/><path d="M -4 -4 L 4 4" stroke="#304F70" stroke-width="2.5" stroke-linecap="round"/></g>`).join('');
  const layers = [
    ['01-housing', `<rect x="35" y="29" width="954" height="954" rx="220" fill="url(#metal)" filter="url(#bodyShadow)"/><rect x="39" y="33" width="946" height="946" rx="216" fill="none" stroke="#CAE7F7" stroke-opacity=".62" stroke-width="2"/>`],
    ['02-enamel-face', `<rect x="56" y="50" width="912" height="912" rx="204" fill="#011A3B"/><rect x="61" y="55" width="902" height="902" rx="199" fill="url(#enamel)"/><rect x="65" y="59" width="894" height="894" rx="195" fill="none" stroke="url(#glassSheen)" stroke-width="6"/>`],
    ['03-blueprint-grid', `<g clip-path="url(#panelClip)" stroke="${t.grid}" stroke-width="1.3" opacity=".19" fill="none">${grid}<rect x="103" y="97" width="818" height="818" rx="160"/></g>`],
    ['04-intake-bezel', `<circle cx="512" cy="514" r="414" fill="#032048" opacity=".62"/><circle cx="512" cy="508" r="411" fill="url(#rim)"/><circle cx="512" cy="508" r="406" fill="none" stroke="#F1FCFF" stroke-opacity=".58" stroke-width="2"/><circle cx="512" cy="510" r="396" fill="#032344"/><circle cx="512" cy="515" r="391" fill="url(#well)"/>`],
    ['05-intake-depth', `<circle cx="512" cy="515" r="388" fill="none" stroke="#000B21" stroke-opacity=".5" stroke-width="8"/><path d="M 131 577 A 389 389 0 0 0 893 577" fill="none" stroke="#96E4FF" stroke-opacity=".33" stroke-width="3"/><circle cx="512" cy="512" r="300" fill="none" stroke="#A9E5FF" stroke-opacity=".08" stroke-width="1.5"/>`],
    ['06-fasteners', screws],
    ['07-blade-depth', `<g filter="url(#rotorShadow)">${blades('<use href="#blade" fill="url(#bladeSide)"/>',12)}</g>`],
    ['08-sculpted-blades', blades(`<use href="#blade" fill="url(#porcelain)" stroke="url(#bladeEdge)" stroke-width="3.5" stroke-linejoin="round"/><path d="M -38 -84 C -105 -162 -243 -164 -187 -244 C -165 -290 -145 -307 -105 -308 C -35 -317 54 -312 63 -276 C 77 -225 54 -164 -38 -84 Z" fill="url(#bladeCrown)"/><path d="M -177 -255 C -122 -245 -29 -155 21 -87 C -29 -159 -81 -275 -117 -308" fill="url(#ridge)" opacity=".82"/><path d="M -192 -244 C -174 -290 -151 -314 -111 -315 C -44 -323 45 -320 66 -290" fill="none" stroke="#FFFFFF" stroke-opacity=".86" stroke-width="3" stroke-linecap="round"/>`)],
    ['09-hub-bearing', `<g filter="url(#hubShadow)"><circle cx="512" cy="515" r="83" fill="#082843"/><circle cx="512" cy="510" r="80" fill="url(#hubRing)"/><circle cx="512" cy="510" r="72" fill="#718CA2"/></g>`],
    ['10-hub-cap', `<circle cx="512" cy="507" r="68" fill="url(#hubFace)"/><circle cx="512" cy="507" r="65" fill="none" stroke="#FFFFFF" stroke-opacity=".48" stroke-width="2"/><path d="M 468 495 A 48 48 0 0 1 539 466" fill="none" stroke="#FFFFFF" stroke-opacity=".62" stroke-width="4" stroke-linecap="round"/><circle cx="512" cy="507" r="46" fill="none" stroke="#68899D" stroke-opacity=".12" stroke-width="1"/>`],
    ['11-housing-highlight', `<path d="M 53 253 C 53 122 119 48 252 48 H 766" fill="none" stroke="#FFFFFF" stroke-opacity=".62" stroke-width="3" stroke-linecap="round"/><path d="M 970 760 C 970 897 903 970 772 970 H 252" fill="none" stroke="#315B82" stroke-opacity=".75" stroke-width="3"/>`],
  ];
  const wrap = (items) => `<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="1024" height="1024" viewBox="0 0 1024 1024"><title>Fannic — layered exhaust fan</title>${defs}${items.map(([id,s])=>`<g id="${id}" data-name="${id}">${s}</g>`).join('')}</svg>`;
  return {layers,wrap};
}

(async()=>{
  await fs.mkdir(out,{recursive:true});
  for (const [name,theme] of Object.entries(themes)) {
    const {layers,wrap}=artwork(theme);
    const svg=wrap(layers);
    const svgName=name==='Default'?'AppIcon-Source.svg':`AppIcon-${name}.svg`;
    const pngName=name==='Light'?'AppIcon-Light-Source.png':`AppIcon-${name}.png`;
    await fs.writeFile(path.join(out,svgName),svg);
    await sharp(Buffer.from(svg),{density:192}).resize(1024,1024).png().toFile(path.join(out,pngName));
    const layerDir=path.join(out,'Layers',name);
    await fs.mkdir(layerDir,{recursive:true});
    for (const layer of layers) await fs.writeFile(path.join(layerDir,`${layer[0]}.svg`),wrap([layer]));
    await fs.writeFile(path.join(layerDir,'Rotor.svg'),wrap(layers.slice(6,10)));
    console.log(`${name}: ${layers.length} editable SVG layers, 1024px raster export`);
  }
})().catch(e=>{console.error(e);process.exitCode=1});
