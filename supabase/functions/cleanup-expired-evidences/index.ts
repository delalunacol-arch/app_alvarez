import { createClient } from "npm:@supabase/supabase-js@2"
Deno.serve(async req => {
  const secret=Deno.env.get("CLEANUP_SECRET")
  if(req.method!=="POST") return new Response(null,{status:405})
  if(!secret || req.headers.get("x-cleanup-secret")!==secret) return new Response(null,{status:403})
  const body=await req.json().catch(()=>null)
  if(typeof body?.dry_run!=="boolean") return new Response(null,{status:400})
  const client=createClient(Deno.env.get("SUPABASE_URL")!,Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!)
  let count=0
  for(let batch=0;batch<10;batch++){
    const {data,error}=await client.rpc("cleanup_candidates",{p_dry:body.dry_run})
    if(error) return new Response("Error de consulta",{status:502})
    if(body.dry_run)return Response.json({dry_run:true,candidates_in_batch:data.length})
    for(const row of data){
      const removal=await client.storage.from("raices-evidence").remove([row.path])
      if(removal.error) return new Response("Error de Storage",{status:502})
      const result=await client.rpc("finish_cleanup",{p_id:row.id,p_path:row.path})
      if(result.error) return new Response("Error al confirmar",{status:502})
      count++
    }
    if(data.length<100)break
  }
  return Response.json({processed:count})
})
