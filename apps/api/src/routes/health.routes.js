const express=require('express');
const {readEnv,getSecret}=require('../config/env');
const router=express.Router();
router.get('/live',(_req,res)=>res.json({success:true,status:'alive',service:'aquaculture-api',timestamp:new Date().toISOString()}));
router.get('/ready',(_req,res)=>{
 const env=readEnv(),configured=Boolean(env.SUPABASE_URL&&env.SUPABASE_PUBLISHABLE_KEY&&getSecret(env));
 return res.status(configured?200:503).json({success:configured,status:configured?'configured':'configuration_incomplete',checks:{supabaseConfiguration:configured}});
});
module.exports=router;
