#!/usr/bin/env python3
"""Build offline HTML, editable PPTX and DOCX using Python's standard library.

Only writes artifacts next to this file. Does not build or change the app.
"""
from pathlib import Path
import html
import json
import re
import textwrap
import xml.etree.ElementTree as ET
from zipfile import ZipFile, ZIP_DEFLATED

ROOT = Path(__file__).resolve().parent
DATA = json.loads((ROOT / 'slides.json').read_text())
SPEECH = (ROOT / 'speech.md').read_text()
BG, PANEL, INK, MUTED, GREEN, AMBER = '101C2B', '1C2C3F', 'F3F6F9', 'ADBFCE', '9DE6CE', 'F6C28B'
A = 'http://schemas.openxmlformats.org/drawingml/2006/main'
P = 'http://schemas.openxmlformats.org/presentationml/2006/main'
R = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships'
REL = 'http://schemas.openxmlformats.org/package/2006/relationships'
CT = 'http://schemas.openxmlformats.org/package/2006/content-types'
W = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main'

def esc(s): return html.escape(str(s), quote=True)
def emu(x): return str(round(x * 914400))
def xfile(z, name, content): z.writestr(name, '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>' + content)
def rels(items):
    return '<Relationships xmlns="%s">%s</Relationships>' % (REL, ''.join('<Relationship Id="%s" Type="%s" Target="%s"/>' % (i, R + '/' + t, esc(target)) for i, t, target in items))
def notes(s):
    heading = s.get('speech_heading')
    spoken = ''
    if heading:
        start = SPEECH.index(heading)
        end = SPEECH.find('\n## ', start + 1)
        spoken = SPEECH[start:end if end >= 0 else None]
    return f"{s['speaker']} · {s['time']}\n\n{s['notes']}\n\n{spoken}".strip()

# PPTX: editable native shapes and speaker notes.
class Canvas:
    def __init__(self): self.parts = []; self.n = 1
    def box(self, x, y, w, h, color=PANEL, circle=False, line=None):
        self.n += 1
        ln = f'<a:ln w="18000"><a:solidFill><a:srgbClr val="{line}"/></a:solidFill></a:ln>' if line else '<a:ln><a:noFill/></a:ln>'
        self.parts.append(f'<p:sp><p:nvSpPr><p:cNvPr id="{self.n}" name="Shape {self.n}"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr><p:spPr><a:xfrm><a:off x="{emu(x)}" y="{emu(y)}"/><a:ext cx="{emu(w)}" cy="{emu(h)}"/></a:xfrm><a:prstGeom prst="{"ellipse" if circle else "roundRect"}"><a:avLst/></a:prstGeom><a:solidFill><a:srgbClr val="{color}"/></a:solidFill>{ln}</p:spPr></p:sp>')
    def text(self, x, y, w, h, value, size=20, color=INK, bold=False):
        self.n += 1
        paragraphs = []
        for line in str(value).split('\n'):
            paragraphs.append(f'<a:p><a:pPr><a:lnSpc><a:spcPct val="115000"/></a:lnSpc><a:spcAft><a:spcPts val="700"/></a:spcAft></a:pPr><a:r><a:rPr lang="ru-RU" sz="{int(size*100)}" b="{int(bold)}"><a:solidFill><a:srgbClr val="{color}"/></a:solidFill><a:latin typeface="Arial"/><a:cs typeface="Arial"/></a:rPr><a:t>{esc(line)}</a:t></a:r><a:endParaRPr lang="ru-RU" sz="{int(size*100)}"/></a:p>')
        self.parts.append(f'<p:sp><p:nvSpPr><p:cNvPr id="{self.n}" name="Text {self.n}"/><p:cNvSpPr txBox="1"/><p:nvPr/></p:nvSpPr><p:spPr><a:xfrm><a:off x="{emu(x)}" y="{emu(y)}"/><a:ext cx="{emu(w)}" cy="{emu(h)}"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom><a:noFill/><a:ln><a:noFill/></a:ln></p:spPr><p:txBody><a:bodyPr wrap="square" lIns="0" tIns="0" rIns="0" bIns="0" anchor="t"/><a:lstStyle/>{"".join(paragraphs)}</p:txBody></p:sp>')
    def xml(self):
        return f'<p:sld xmlns:a="{A}" xmlns:r="{R}" xmlns:p="{P}"><p:cSld><p:bg><p:bgPr><a:solidFill><a:srgbClr val="{BG}"/></a:solidFill><a:effectLst/></p:bgPr></p:bg><p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/><a:chOff x="0" y="0"/><a:chExt cx="0" cy="0"/></a:xfrm></p:grpSpPr>{"".join(self.parts)}</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sld>'

def make_slide(s, index):
    c = Canvas()
    c.box(.62, .39, .42, .055, GREEN)
    c.text(.65, .66, 12, .3, s['eyebrow'], 11, GREEN, True)
    if s['layout'] == 'cover':
        c.text(.65, 1.45, 8.2, 1.9, s['title'], 43, INK, True)
        c.text(.68, 3.65, 7.7, 1.1, s['lead'], 23, MUTED)
        c.box(.68, 5.2, 7.1, .52, PANEL)
        c.text(.9, 5.34, 6.7, .3, s['status'], 12, GREEN, True)
        c.text(.68, 6.0, 9.5, .4, DATA['team'], 18)
        c.box(9.0, 2.7, 3.0, .04, GREEN)
        for x, label in [(8.85, 'A'), (11.0, 'B')]:
            c.box(x, 2.15, 1.15, 1.15, PANEL, True, GREEN)
            c.text(x+.34, 2.4, .55, .55, label, 30, GREEN, True)
        c.text(9.15, 3.65, 3, 1, 'ПРЯМОЙ ЛИНК\nBLUETOOTH LE', 14, MUTED)
    else:
        size = 29 if len(s['title']) > 48 else 32
        c.text(.65, 1.15, 12.02, .98, s['title'], size, INK, True)
        c.text(.68, 2.05, 12, .55, s['lead'], 18, MUTED)
        layout = s['layout']
        if layout in ('cards', 'closing'):
            for i, card in enumerate(s['cards']):
                x = .68 + i*4.08
                c.box(x, 2.85, 3.82, 3.18)
                c.text(x+.22, 3.1, 3.4, .35, card['label'], 10.5, GREEN, True)
                c.text(x+.22, 3.62, 3.4, .65, card['title'], 22, INK, True)
                c.text(x+.22, 4.35, 3.4, 1.62, card['text'], 17.5, MUTED)
        elif layout in ('flow', 'demo'):
            steps = s['steps']; width = 11.98/len(steps); y = 2.95
            for i, step in enumerate(steps):
                x = .68 + i*width
                c.box(x, y, width-.18, 2.15)
                c.text(x+.18, y+.22, width-.5, .3, f'{i+1:02}', 12, GREEN, True)
                c.text(x+.18, y+.75, width-.48, .55, step['title'], 20, INK, True)
                c.text(x+.18, y+1.25, width-.48, .88, step['text'], 15.5, MUTED)
                if i < len(steps)-1: c.text(x+width-.22, y+.85, .3, .4, '›', 22, GREEN, True)
            c.text(.8, 5.5, 11.9, .65, s['callout'], 19, GREEN)
        elif layout == 'evidence':
            for i, row in enumerate(s['rows']):
                y = 2.76+i*.79; color = GREEN if row['tone']=='green' else AMBER
                c.box(.68, y, 11.98, .67)
                c.text(.9, y+.14, 1.8, .35, row['label'], 10, color, True)
                c.text(2.7, y+.11, 4.15, .45, row['title'], 17, INK, True)
                c.text(7.05, y+.13, 5.3, .45, row['text'], 12.5, MUTED)
        c.text(.72, 6.45, 11.95, .53, s['bottom'], 14, GREEN if layout!='evidence' else MUTED)
    c.text(.68, 7.12, 8, .22, f"SENTINEL MESH · {DATA['version']} · {s['speaker']}", 9, MUTED)
    c.text(10.82, 7.09, 1.85, .25, f"{index:02} / {len(DATA['slides']):02}   ·   {s['time']}", 9, MUTED)
    return c.xml()

def build_pptx():
    """Use a standard PowerPoint package as base; keep its master/layout/theme intact.

    Speaker notes are available in speech.docx and offline HTML. Keeping this
    mobile-compatible deck free of custom note-master parts reduces complexity.
    """
    for prefix, uri in [('a',A),('p',P),('r',R)]: ET.register_namespace(prefix,uri)
    with ZipFile(ROOT/'office-template.pptx') as source:
        parts={name:source.read(name) for name in source.namelist()}
    prs=ET.fromstring(parts['ppt/presentation.xml'])
    relations=ET.fromstring(parts['ppt/_rels/presentation.xml.rels'])
    types=ET.fromstring(parts['[Content_Types].xml'])
    blank=next(name for name,body in parts.items() if name.startswith('ppt/slideLayouts/') and name.endswith('.xml') and '/_rels/' not in name and ET.fromstring(body).attrib.get('type')=='blank')
    ids=ET.Element('{'+P+'}sldIdLst')
    size=prs.find('{'+P+'}sldSz')
    size.set('cx','12192000');size.set('cy','6858000');size.set('type','screen16x9')
    prs.insert(list(prs).index(size),ids)
    maxid=max(int(r.attrib['Id'][3:]) for r in relations)
    for i,slide in enumerate(DATA['slides'],1):
        rid=f'rId{maxid+i}'
        ET.SubElement(ids,'{'+P+'}sldId',{'id':str(255+i),'{'+R+'}id':rid})
        ET.SubElement(relations,'{'+REL+'}Relationship',{'Id':rid,'Type':R+'/slide','Target':f'slides/slide{i}.xml'})
        ET.SubElement(types,'{'+CT+'}Override',{'PartName':f'/ppt/slides/slide{i}.xml','ContentType':'application/vnd.openxmlformats-officedocument.presentationml.slide+xml'})
        parts[f'ppt/slides/slide{i}.xml']=('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'+make_slide(slide,i)).encode()
        parts[f'ppt/slides/_rels/slide{i}.xml.rels']=('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'+rels([('rId1','slideLayout','../slideLayouts/'+blank.rsplit('/',1)[1])])).encode()
    parts['ppt/presentation.xml']=ET.tostring(prs,encoding='utf-8',xml_declaration=True)
    parts['ppt/_rels/presentation.xml.rels']=ET.tostring(relations,encoding='utf-8',xml_declaration=True)
    parts['[Content_Types].xml']=ET.tostring(types,encoding='utf-8',xml_declaration=True)
    # Refresh the template's slide count and remove its default thumbnail.
    if 'docProps/app.xml' in parts:
        app=ET.fromstring(parts['docProps/app.xml'])
        for el in app.iter():
            if el.tag.endswith('}Slides'):el.text=str(len(DATA['slides']))
        parts['docProps/app.xml']=ET.tostring(app,encoding='utf-8',xml_declaration=True)
    with ZipFile(ROOT/'presentation.pptx','w',ZIP_DEFLATED) as out:
        for name,body in parts.items():out.writestr(name,body)

# DOCX: paragraphs and real tables, A4, styled headings and page numbering.
def plain(s): return re.sub(r'\*\*(.*?)\*\*',r'\1',s).replace('`','')
def wp(text, style='Normal', bold=False):
    return f'<w:p><w:pPr><w:pStyle w:val="{style}"/></w:pPr><w:r><w:rPr>{"<w:b/>" if bold else ""}</w:rPr><w:t xml:space="preserve">{esc(plain(text))}</w:t></w:r></w:p>'
def table(lines):
    rows = [[plain(c.strip()) for c in line.strip().strip('|').split('|')] for line in lines if not re.match(r'^\|[\s:|\-]+\|$',line)]
    width = 9600//len(rows[0]); out = ['<w:tbl><w:tblPr><w:tblW w:w="9600" w:type="dxa"/><w:tblBorders>'+''.join(f'<w:{e} w:val="single" w:sz="4" w:color="D4DDE4"/>' for e in ['top','left','bottom','right','insideH','insideV'])+'</w:tblBorders><w:tblLayout w:type="fixed"/></w:tblPr><w:tblGrid>'+''.join(f'<w:gridCol w:w="{width}"/>' for _ in rows[0])+'</w:tblGrid>']
    for i,row in enumerate(rows):
        out.append('<w:tr><w:trPr>'+('<w:tblHeader/>' if i==0 else '')+'<w:cantSplit/></w:trPr>')
        for cell in row:
            out.append(f'<w:tc><w:tcPr><w:tcW w:w="{width}" w:type="dxa"/>'+('<w:shd w:fill="E8F3EF"/>' if i==0 else '')+'</w:tcPr>'+wp(cell,'TableText',i==0)+'</w:tc>')
        out.append('</w:tr>')
    return ''.join(out)+'</w:tbl>'+wp('')
def md_document(md):
    lines=md.splitlines(); out=[]; i=0
    while i<len(lines):
        line=lines[i].strip()
        if not line: i+=1; continue
        if line.startswith('|'):
            block=[]
            while i<len(lines) and lines[i].strip().startswith('|'): block.append(lines[i].strip()); i+=1
            out.append(table(block)); continue
        if line.startswith('#'):
            count=len(line)-len(line.lstrip('#')); out.append(wp(line.lstrip('#').strip(),'Title' if count==1 else ('Heading1' if count==2 else 'Heading2')))
        else:
            # Keep list items as individually readable paragraphs without adding numbering dependencies.
            out.append(wp(line))
        i+=1
    return ''.join(out)
def build_docx(source, filename):
    with ZipFile(ROOT/filename,'w',ZIP_DEFLATED) as z:
        xfile(z,'[Content_Types].xml',f'<Types xmlns="{CT}"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/><Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/><Override PartName="/word/footer1.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.footer+xml"/></Types>')
        xfile(z,'_rels/.rels',rels([('rId1','officeDocument','word/document.xml')]))
        xfile(z,'word/_rels/document.xml.rels',rels([('rId1','styles','styles.xml'),('rId2','footer','footer1.xml')]))
        styles=[('Normal','Обычный',22,'233345',False),('Title','Название',36,'153C43',True),('Heading1','Заголовок 1',28,'153C43',True),('Heading2','Заголовок 2',24,'153C43',True),('TableText','Текст таблицы',19,'233345',False)]
        styles_xml=''
        for sid,name,size,color,bold in styles:
            heading=sid in ['Title','Heading1','Heading2']
            outline=f'<w:outlineLvl w:val="{0 if sid=="Heading1" else 1}"/>' if sid.startswith('Heading') else ''
            styles_xml+=f'<w:style w:type="paragraph" w:styleId="{sid}"'+(' w:default="1"' if sid=='Normal' else '')+f'><w:name w:val="{name}"/>'+('' if sid=='Normal' else '<w:basedOn w:val="Normal"/>')+f'<w:pPr><w:spacing w:before="{220 if heading else 0}" w:after="{130 if heading else 100}" w:line="276" w:lineRule="auto"/>'+('<w:keepNext/>' if heading else '')+outline+f'</w:pPr><w:rPr><w:rFonts w:ascii="Arial" w:hAnsi="Arial"/><w:color w:val="{color}"/><w:sz w:val="{size}"/><w:lang w:val="ru-RU"/>'+('<w:b/>' if bold else '')+'</w:rPr></w:style>'
        xfile(z,'word/styles.xml',f'<w:styles xmlns:w="{W}"><w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="Arial" w:hAnsi="Arial"/><w:sz w:val="22"/><w:lang w:val="ru-RU"/></w:rPr></w:rPrDefault></w:docDefaults>{styles_xml}</w:styles>')
        xfile(z,'word/footer1.xml',f'<w:ftr xmlns:w="{W}"><w:p><w:pPr><w:jc w:val="right"/></w:pPr><w:r><w:t>Sentinel Mesh · v0.1 · </w:t></w:r><w:fldSimple w:instr="PAGE"/></w:p></w:ftr>')
        section='<w:sectPr><w:footerReference w:type="default" r:id="rId2"/><w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1134" w:right="1134" w:bottom="1134" w:left="1134" w:header="567" w:footer="567"/></w:sectPr>'
        xfile(z,'word/document.xml',f'<w:document xmlns:w="{W}" xmlns:r="{R}"><w:body>{md_document((ROOT/source).read_text())}{section}</w:body></w:document>')

# Offline HTML with CSS print layout and speaker notes.
CSS = '''
*{box-sizing:border-box}html,body{margin:0;height:100%;overflow:hidden;background:#08121c;color:#f3f6f9;font-family:Arial,sans-serif}body{position:relative}.stage{position:absolute;left:50%;top:50%;width:1280px;height:720px;flex-shrink:0;transform-origin:center}.slide{display:none;position:absolute;inset:0;background:#101c2b;padding:64px 65px 52px}.slide.active{display:block}.eyebrow{font-size:13px;font-weight:700;letter-spacing:1.9px;color:#9de6ce;margin:0 0 23px}.eyebrow:before{content:'';position:absolute;top:36px;width:40px;height:5px;border-radius:4px;background:#9de6ce}h1{font-size:43px;letter-spacing:-1.3px;line-height:1.12;margin:0 0 17px;max-width:1150px}h1.long{font-size:37px}.lead{font-size:24px;color:#adbfce;line-height:1.35;white-space:pre-line;margin:0}.cards{display:grid;grid-template-columns:repeat(3,1fr);gap:22px;margin-top:45px}.card{background:#1c2c3f;border-radius:14px;padding:27px 23px;height:305px}.label{color:#9de6ce;font-size:12px;letter-spacing:1px;font-weight:700}.card h2{font-size:28px;letter-spacing:-.4px;margin:35px 0 23px}.card p{font-size:22px;color:#adbfce;line-height:1.52;white-space:pre-line;margin:0}.bottom{position:absolute;left:68px;right:60px;bottom:67px;color:#9de6ce;font-size:18px;line-height:1.25}.footer{position:absolute;left:68px;right:60px;bottom:24px;display:flex;justify-content:space-between;color:#adbfce;font-size:11px;letter-spacing:.3px}.flow{display:flex;gap:15px;margin-top:58px}.step{position:relative;flex:1;background:#1c2c3f;border-radius:14px;padding:25px 18px;height:205px}.step:not(:last-child):after{content:'›';position:absolute;right:-14px;top:76px;color:#9de6ce;font-size:30px;z-index:2}.step .label{font-size:14px}.step h2{font-size:25px;margin:32px 0 19px}.step p{font-size:20px;line-height:1.35;color:#adbfce;white-space:pre-line;margin:0}.callout{font-size:23px;margin-top:37px;color:#9de6ce}.evidence{display:grid;gap:12px;margin-top:34px}.row{display:grid;grid-template-columns:175px 395px 1fr;align-items:center;background:#1c2c3f;border-radius:10px;padding:17px 22px;gap:13px;min-height:65px}.row h2{font-size:22px;margin:0}.row p{font-size:17px;line-height:1.3;margin:0;color:#adbfce}.row.amber .label{color:#f6c28b}.cover h1{font-size:65px;white-space:pre-line;margin-top:61px;max-width:800px}.cover .lead{font-size:30px;margin-top:26px;max-width:780px}.status{display:inline-block;background:#1c2c3f;color:#9de6ce;border-radius:10px;padding:17px 20px;font-size:15px;letter-spacing:1px;margin-top:38px}.team{font-size:23px;margin-top:24px}.network{position:absolute;right:63px;top:210px;width:310px;height:220px}.cover .date{position:absolute;right:80px;bottom:140px;font-size:15px;color:#adbfce}.notes{display:none;position:fixed;right:18px;top:18px;width:min(610px,85vw);max-height:80vh;overflow:auto;background:#fff;color:#152431;box-shadow:0 12px 50px #000b;border-radius:12px;padding:24px;white-space:pre-line;font-size:17px;line-height:1.5;z-index:9}.notes.open{display:block}.controls{position:fixed;bottom:8px;left:50%;transform:translateX(-50%);display:flex;align-items:center;gap:8px;z-index:4;font-size:12px;background:#08121ce8;padding:6px 10px;border-radius:20px;color:#adbfce}.controls button{background:#1c2c3f;color:#f3f6f9;border:1px solid #405469;border-radius:12px;cursor:pointer;padding:7px 12px}.controls button:hover{background:#34516c}.controls select{background:#1c2c3f;color:#f3f6f9;border:0;max-width:170px;padding:5px;border-radius:8px}.hint{padding:0 5px}@page{size:338.67mm 190.5mm;margin:0}@media print{html,body{height:auto;overflow:visible;display:block;background:#101c2b;-webkit-print-color-adjust:exact;print-color-adjust:exact}.stage{position:relative;left:0;top:0;width:1280px;height:auto;transform:none!important}.slide,.slide.active{position:relative;display:block;width:1280px;height:720px;break-after:page;page-break-after:always}.slide:last-child{break-after:auto;page-break-after:auto}.controls,.notes{display:none!important}}
'''
def build_html():
    all_slides=[]
    for i,s in enumerate(DATA['slides'],1):
        cls='slide'+(' active' if i==1 else '')+(' cover' if s['layout']=='cover' else '')
        title=esc(s['title']).replace('\n','<br>')
        parts=[f'<section class="{cls}" aria-label="Слайд {i}: {esc(s["title"])}"><div class="eyebrow">{esc(s["eyebrow"])}</div><h1 class="{"long" if len(s["title"])>48 else ""}">{title}</h1><p class="lead">{esc(s["lead"])}</p>']
        if s['layout']=='cover':
            parts += [f'<div class="status">{esc(s["status"])}</div><div class="team">{esc(DATA["team"])}</div>', '<svg class="network" viewBox="0 0 310 220" role="img" aria-label="Два устройства A и B связаны прямым BLE-линком"><path d="M65 70H245" stroke="#9de6ce" stroke-width="3"/><circle cx="65" cy="70" r="52" fill="#1c2c3f" stroke="#9de6ce" stroke-width="2"/><circle cx="245" cy="70" r="52" fill="#1c2c3f" stroke="#9de6ce" stroke-width="2"/><g fill="#9de6ce" font-size="38" text-anchor="middle" font-family="Arial"><text x="65" y="83">A</text><text x="245" y="83">B</text></g><text x="155" y="172" fill="#adbfce" text-anchor="middle" font-size="17" font-family="Arial">ПРЯМОЙ ЛИНК / BLE</text></svg>',f'<div class="date">{esc(DATA["date"])}</div>']
        if s['layout'] in ('cards','closing'):
            parts += ['<div class="cards">'+''.join(f'<article class="card"><div class="label">{esc(a["label"])}</div><h2>{esc(a["title"])}</h2><p>{esc(a["text"])}</p></article>' for a in s['cards'])+'</div>']
        if s['layout'] in ('flow','demo'):
            parts += ['<div class="flow">'+''.join(f'<article class="step"><div class="label">{j:02}</div><h2>{esc(a["title"])}</h2><p>{esc(a["text"])}</p></article>' for j,a in enumerate(s['steps'],1))+'</div>',f'<div class="callout">{esc(s["callout"])}</div>']
        if s['layout']=='evidence':
            parts+=['<div class="evidence">'+''.join(f'<div class="row {a["tone"]}"><div class="label">{esc(a["label"])}</div><h2>{esc(a["title"])}</h2><p>{esc(a["text"])}</p></div>' for a in s['rows'])+'</div>']
        if 'bottom' in s: parts += [f'<div class="bottom">{esc(s["bottom"])}</div>']
        parts += [f'<footer class="footer"><span>SENTINEL MESH · {esc(DATA["version"])} · {esc(s["speaker"])}</span><span>{i:02} / {len(DATA["slides"]):02} · {esc(s["time"])}</span></footer></section>']
        all_slides.append(''.join(parts))
    note_json=json.dumps([notes(s) for s in DATA['slides']],ensure_ascii=False).replace('<','\\u003c')
    options=''.join(f'<option value="{i}">{i+1}. {esc(s["title"])}</option>' for i,s in enumerate(DATA['slides']))
    script='''
const slides=[...document.querySelectorAll('.slide')], select=document.querySelector('select'), note=document.querySelector('.notes');
let current=Math.max(0,Math.min(slides.length-1,(parseInt(location.hash.slice(1))||1)-1));
function fit(){document.querySelector('.stage').style.transform='translate(-50%, -50%) scale('+Math.min(innerWidth/1280,(innerHeight-35)/720)+')'}
function show(index){current=Math.max(0,Math.min(slides.length-1,index)); slides.forEach((s,i)=>s.classList.toggle('active',i===current));select.value=current;note.textContent=NOTES[current];history.replaceState(null,'','#'+(current+1));document.title='Sentinel Mesh · '+(current+1)+' / '+slides.length}
function toggleNotes(){note.classList.toggle('open')}
document.querySelector('[data-prev]').onclick=()=>show(current-1);document.querySelector('[data-next]').onclick=()=>show(current+1);select.onchange=()=>show(+select.value);document.querySelector('[data-notes]').onclick=toggleNotes;
document.querySelector('[data-full]').onclick=()=>{if(document.fullscreenElement){document.exitFullscreen()}else{document.documentElement.requestFullscreen().catch(()=>{})}};
addEventListener('keydown',e=>{if(e.target.tagName==='SELECT')return;if(['ArrowRight','PageDown',' '].includes(e.key)){e.preventDefault();show(current+1)}if(['ArrowLeft','PageUp'].includes(e.key)){e.preventDefault();show(current-1)}if(e.key==='Home')show(0);if(e.key==='End')show(slides.length-1);if(e.key.toLowerCase()==='n')toggleNotes();if(e.key==='Escape')note.classList.remove('open')});addEventListener('resize',fit);show(current);fit();
'''
    (ROOT/'presentation.html').write_text('<!doctype html><html lang="ru"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Sentinel Mesh</title><style>'+CSS+'</style></head><body><main class="stage">'+''.join(all_slides)+'</main><aside class="notes" aria-label="Заметки выступающего"></aside><nav class="controls" aria-label="Управление презентацией"><button data-prev aria-label="Предыдущий слайд">←</button><select aria-label="Выбрать слайд">'+options+'</select><button data-next aria-label="Следующий слайд">→</button><button data-notes>Заметки · N</button><button data-full>Полный экран</button></nav><script>const NOTES='+note_json+';'+script+'</script></body></html>')


def verify_packages():
    import posixpath
    counts={}
    for path in [ROOT/'presentation.pptx',ROOT/'report.docx',ROOT/'speech.docx',ROOT/'team-plan.docx']:
        with ZipFile(path) as z:
            assert z.testzip() is None
            names=set(z.namelist()); count=0
            for name in names:
                if name.endswith(('.xml','.rels')):
                    root=ET.fromstring(z.read(name));count+=1
                    if name.endswith('.rels'):
                        # Relationships are relative to the source part, not the _rels folder.
                        base='' if name=='_rels/.rels' else posixpath.dirname(posixpath.dirname(name))
                        ids=[]
                        for rel in root:
                            ids.append(rel.attrib['Id'])
                            if rel.attrib.get('TargetMode')!='External':
                                target=posixpath.normpath(posixpath.join(base,rel.attrib['Target']))
                                assert target in names,(name,target)
                        assert len(set(ids))==len(ids)
            counts[path.name]={'xml_parts':count,'bytes':path.stat().st_size}
    return counts

if __name__=='__main__':
    assert len(DATA['slides'])==11
    build_pptx();build_html()
    for source,out in [('report.md','report.docx'),('speech.md','speech.docx'),('team-plan.md','team-plan.docx')]: build_docx(source,out)
    print(json.dumps(verify_packages(),ensure_ascii=False,indent=2))
