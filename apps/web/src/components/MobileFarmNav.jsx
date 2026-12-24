import { useEffect, useRef, useState } from 'react'

const key='aquaculture-mobile-navigation-v1'
const defaults=['dashboard','feeding','ponds','stocking']
export default function MobileFarmNav({modules,active,onSelect,onSignOut}){
 const [saved,setSaved]=useState(()=>{try{const v=JSON.parse(localStorage.getItem(key));return Array.isArray(v)?v:defaults}catch{return defaults}})
 const [more,setMore]=useState(false),[editing,setEditing]=useState(false),[drag,setDrag]=useState(null)
 const timer=useRef(null),start=useRef(null),dragRef=useRef(null),suppress=useRef(false)
 const ids=modules.map(m=>m.id)
 const primary=[...new Set([...saved,...defaults,...ids])].filter(id=>ids.includes(id)).slice(0,4)
 const secondary=modules.filter(m=>!primary.includes(m.id))
 useEffect(()=>{localStorage.setItem(key,JSON.stringify(saved))},[saved])
 useEffect(()=>()=>clearTimeout(timer.current),[])
 function swap(from,to){
  if(!from||!to||from===to||!ids.includes(from)||!ids.includes(to))return
  const next=[...primary],a=next.indexOf(from),b=next.indexOf(to)
  if(a>=0&&b>=0)[next[a],next[b]]=[next[b],next[a]]
  else if(a>=0)next[a]=to
  else if(b>=0)next[b]=from
  setSaved(next)
 }
 function down(e,id){
  if(e.button!==0)return
  suppress.current=false
  start.current={x:e.clientX,y:e.clientY,id}
  const el=e.currentTarget
  clearTimeout(timer.current)
  timer.current=setTimeout(()=>{
   dragRef.current=id;setDrag(id);setEditing(true);setMore(true);suppress.current=true
   el.setPointerCapture?.(e.pointerId)
  },450)
 }
 function move(e){
  if(!dragRef.current){if(start.current&&Math.hypot(e.clientX-start.current.x,e.clientY-start.current.y)>10)clearTimeout(timer.current);return}
 }
 function up(e){
  clearTimeout(timer.current)
  if(dragRef.current){
   const target=document.elementFromPoint(e.clientX,e.clientY)?.closest('[data-mobile-module]')?.dataset.mobileModule
   if(target)swap(dragRef.current,target)
   dragRef.current=null;setDrag(null);suppress.current=true
  }
  start.current=null
 }
 function cancel(){clearTimeout(timer.current);dragRef.current=null;setDrag(null);start.current=null}
 function click(id){if(suppress.current){suppress.current=false;return}if(editing){return}onSelect(id);setMore(false)}
 function pointerProps(id){return {'data-mobile-module':id,onPointerDown:e=>down(e,id),onPointerMove:move,onPointerUp:up,onPointerCancel:cancel,onContextMenu:e=>e.preventDefault()}}
 return <nav className="farm-mobile-nav" aria-label="Mobile farm navigation">
 {primary.map(id=>{const item=modules.find(m=>m.id===id);return <button type="button" key={id} {...pointerProps(id)} className={`farm-mobile-nav-item ${active===id?'active':''} ${drag===id?'nav-dragging':''}`} onClick={()=>click(id)}><i className={`bi ${item.icon}`}/><span>{item.label}</span></button>})}
 <div className="farm-mobile-more-wrap"><button type="button" className={`farm-mobile-nav-item ${more?'active':''}`} onClick={()=>{setMore(v=>!v);setEditing(false)}} aria-expanded={more}><i className="bi bi-three-dots"/><span>More</span></button>
 {more&&<div className="farm-mobile-more-menu">
 <button type="button" onClick={()=>setEditing(v=>!v)}><i className={`bi ${editing?'bi-check-lg':'bi-sliders'}`}/>{editing?'Done editing':'Customize navigation'}</button>
 {editing&&<p className="nav-edit-hint">Drag an icon onto another to swap. Move modules between More and the bottom bar.</p>}
 {editing&&primary.map(id=>{const item=modules.find(m=>m.id===id);return <button key={id} type="button" {...pointerProps(id)} className="nav-edit-item"><i className={`bi ${item.icon}`}/>{item.label} <i className="bi bi-grip-vertical"/></button>})}
 {secondary.map(item=><button type="button" key={item.id} {...pointerProps(item.id)} className={active===item.id?'active':''} onClick={()=>click(item.id)}><i className={`bi ${item.icon}`}/>{item.label}{editing&&<i className="bi bi-grip-vertical"/>}</button>)}
 {!editing&&<button type="button" onClick={onSignOut}><i className="bi bi-box-arrow-right"/>Sign out</button>}
 </div>}</div></nav>
}
