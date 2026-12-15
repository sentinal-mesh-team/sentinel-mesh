#!/usr/bin/env python3
"""Render editable slide shapes into PDF/PNG via system Cairo, no package install."""
from pathlib import Path
from zipfile import ZipFile
import ctypes as C
import ctypes.util
import math
import re
import xml.etree.ElementTree as ET

ROOT=Path(__file__).resolve().parent
lib=C.CDLL(ctypes.util.find_library('cairo'))
def fn(name,args,ret=None):
    f=getattr(lib,'cairo_'+name);f.argtypes=args;f.restype=ret;return f
ptr=C.c_void_p;d=C.c_double;I=C.c_int;S=C.c_char_p
pdf_surface_create=fn('pdf_surface_create',[S,d,d],ptr)
image_surface_create=fn('image_surface_create',[I,I,I],ptr)
create=fn('create',[ptr],ptr)
destroy=fn('destroy',[ptr]);surface_destroy=fn('surface_destroy',[ptr]);surface_finish=fn('surface_finish',[ptr]);surface_status=fn('surface_status',[ptr],I)
status=fn('status',[ptr],I);paint=fn('paint',[ptr]);show_page=fn('show_page',[ptr]);save=fn('save',[ptr]);restore=fn('restore',[ptr])
translate=fn('translate',[ptr,d,d]);scale=fn('scale',[ptr,d,d]);rectangle=fn('rectangle',[ptr,d,d,d,d]);arc=fn('arc',[ptr,d,d,d,d,d]);new_path=fn('new_path',[ptr]);close_path=fn('close_path',[ptr]);move_to=fn('move_to',[ptr,d,d]);line_to=fn('line_to',[ptr,d,d]);curve_to=fn('curve_to',[ptr,d,d,d,d,d,d]);fill=fn('fill',[ptr]);fill_preserve=fn('fill_preserve',[ptr]);stroke=fn('stroke',[ptr]);set_line_width=fn('set_line_width',[ptr,d]);set_source_rgb=fn('set_source_rgb',[ptr,d,d,d]);select_font_face=fn('select_font_face',[ptr,S,I,I]);set_font_size=fn('set_font_size',[ptr,d]);show_text=fn('show_text',[ptr,S]);write_png=fn('surface_write_to_png',[ptr,S],I)
class TextExtents(C.Structure):_fields_=[(x,d) for x in ['x_bearing','y_bearing','width','height','x_advance','y_advance']]
text_extents=fn('text_extents',[ptr,S,C.POINTER(TextExtents)])
NS={'p':'http://schemas.openxmlformats.org/presentationml/2006/main','a':'http://schemas.openxmlformats.org/drawingml/2006/main'}
def rgb(c,color):
    color=color or 'F3F6F9';set_source_rgb(c,*[int(color[i:i+2],16)/255 for i in [0,2,4]])
def width(c,s):
    t=TextExtents();text_extents(c,s.encode(),C.byref(t));return t.x_advance

def wrap(c,text,maxw):
    out=[];line=''
    for word in text.split(' '):
        candidate=(line+' '+word).strip()
        if line and width(c,candidate)>maxw:out.append(line);line=word
        else:line=candidate
    return out+[line]

def draw(c,root,number,warnings):
    rgb(c,'101C2B');rectangle(c,0,0,960,540);fill(c)
    for sp in root.findall('.//p:spTree/p:sp',NS):
        pr=sp.find('p:spPr',NS);xf=pr.find('a:xfrm',NS)
        off=xf.find('a:off',NS);ext=xf.find('a:ext',NS)
        x,y,w,h=[int(e.attrib[k])/12700 for e,k in [(off,'x'),(off,'y'),(ext,'cx'),(ext,'cy')]]
        geom=pr.find('a:prstGeom',NS)
        color=pr.find('a:solidFill/a:srgbClr',NS)
        if color is not None:
            new_path(c)
            if geom.attrib['prst']=='ellipse':
                save(c);translate(c,x+w/2,y+h/2);scale(c,w/2,h/2);arc(c,0,0,1,0,2*math.pi);restore(c)
            else:
                r=min(7,w/2,h/2)
                move_to(c,x+r,y);line_to(c,x+w-r,y);arc(c,x+w-r,y+r,r,-math.pi/2,0);line_to(c,x+w,y+h-r);arc(c,x+w-r,y+h-r,r,0,math.pi/2);line_to(c,x+r,y+h);arc(c,x+r,y+h-r,r,math.pi/2,math.pi);line_to(c,x,y+r);arc(c,x+r,y+r,r,math.pi,3*math.pi/2);close_path(c)
            rgb(c,color.attrib['val'])
            ln=pr.find('a:ln/a:solidFill/a:srgbClr',NS)
            if ln is not None:
                fill_preserve(c);rgb(c,ln.attrib['val']);set_line_width(c,1);stroke(c)
            else:fill(c)
        body=sp.find('p:txBody',NS)
        if body is None:continue
        para_data=[]
        for p in body.findall('a:p',NS):
            run=p.find('a:r',NS)
            if run is None:continue
            rp=run.find('a:rPr',NS);text=''.join(p.itertext());size=int(rp.attrib.get('sz','2000'))/100
            textcolor=rp.find('a:solidFill/a:srgbClr',NS).attrib['val'];bold=rp.attrib.get('b')=='1'
            para_data.append((text,size,textcolor,bold))
        # Font metrics may differ from PowerPoint. Shrink within this textbox if needed.
        ratio=1
        for attempt in range(4):
            total=0;wrapped=[]
            for text,size,color,bold in para_data:
                select_font_face(c,b'DejaVu Sans',0,int(bold));set_font_size(c,size*ratio)
                lines=wrap(c,text,w)
                wrapped.append((lines,size*ratio,color,bold));total+=len(lines)*size*ratio*1.15+7
            if total-7<=h+1:break
            ratio*=min(.96,h/(total-7))
        if ratio<.9:warnings.add(f'slide {number}: fitted textbox at {x:.0f},{y:.0f}, factor {ratio:.2f}')
        top=y
        for lines,size,color,bold in wrapped:
            select_font_face(c,b'DejaVu Sans',0,int(bold));set_font_size(c,size);rgb(c,color)
            for line in lines:
                move_to(c,x,top+size*.94);show_text(c,line.encode());top+=size*1.15
            top+=7

if __name__=='__main__':
    with ZipFile(ROOT/'presentation.pptx') as z:
        names=sorted([n for n in z.namelist() if re.fullmatch(r'ppt/slides/slide\d+.xml',n)],key=lambda n:int(re.search(r'(\d+)\.xml',n).group(1)))
        roots=[ET.fromstring(z.read(n)) for n in names]
    path=ROOT/'presentation.pdf';surface=pdf_surface_create(str(path).encode(),960,540);c=create(surface);warnings=set()
    for i,root in enumerate(roots,1):draw(c,root,i,warnings);show_page(c)
    assert status(c)==0;destroy(c);surface_finish(surface);assert surface_status(surface)==0;surface_destroy(surface)
    # Contact sheet and readable review images are temporary review artifacts.
    surface=image_surface_create(0,1280,960);c=create(surface);rgb(c,'08121C');paint(c)
    for i,root in enumerate(roots):
        save(c);translate(c,(i%3)*426,(i//3)*240);scale(c,426/960,240/540);draw(c,root,i+1,warnings);restore(c)
    assert write_png(surface,b'/tmp/sentinel-defense-contact.png')==0;destroy(c);surface_destroy(surface)
    for i in [0,6,7]:
        surface=image_surface_create(0,1280,720);c=create(surface);scale(c,4/3,4/3);draw(c,roots[i],i+1,warnings)
        assert write_png(surface,f'/tmp/sentinel-defense-slide-{i+1}.png'.encode())==0;destroy(c);surface_destroy(surface)
    print(f'PDF: {len(roots)} pages, {path.stat().st_size} bytes, Cairo OK')
    for warning in sorted(warnings):print(warning)
