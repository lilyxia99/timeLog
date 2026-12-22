import {randomUUID} from 'node:crypto'
import {due} from '../web/routines.mjs'

export function generate(store,now=Date.now()){
  const state=store.read().snapshot
  for(const rule of state.routines){
    if(!rule.enabled)continue
    const {items,last}=due(rule,now,rule.zone)
    if(rule.through>=last || rule.since>last)continue
    store.write({type:'generate',id:rule.id,at:now,ids:items.map(()=>randomUUID()),
      store:state.store,version:store.version,deviceId:state.store,operationId:randomUUID()}, {scheduler:true})
  }
}
