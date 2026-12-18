require('dotenv').config({path:require('node:path').resolve(__dirname,'../.env')});
const {createApp}=require('./app');
const {readEnv}=require('./config/env');
const env=readEnv();
const server=createApp().listen(env.PORT,()=>console.log(`AquaCulture API listening on port ${env.PORT}`));
function shutdown(signal){console.log(`${signal} received; closing HTTP server`);server.close(error=>{if(error){console.error('Shutdown failed:',error);process.exitCode=1;}});}
process.on('SIGTERM',()=>shutdown('SIGTERM'));process.on('SIGINT',()=>shutdown('SIGINT'));
