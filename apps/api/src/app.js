const express=require('express');
const cors=require('cors');
const helmet=require('helmet');
const {rateLimit}=require('express-rate-limit');
const {readEnv}=require('./config/env');
const healthRoutes=require('./routes/health.routes');
const authRoutes=require('./routes/auth.routes');
const adminRoutes=require('./modules/admin/admin.routes');
const farmRoutes=require('./modules/farm/farm.routes');
const farmOperationsRoutes=require('./modules/farm/operations.routes');
const farmAssetsRoutes=require('./modules/farm/assets.routes');
const farmEquipmentRoutes=require('./modules/farm/equipment.routes');
const farmHarvestSalesRoutes=require('./modules/farm/harvest-sales.routes');
const {createFarmTransferRouter}=require('./modules/farm/transfers.routes');
const farmTransferRoutes=createFarmTransferRouter();
const farmFinanceRoutes=require('./modules/farm/finance.routes');
const farmStaffRoutes=require('./modules/farm/staff.routes');
const waterManagementRoutes=require('./modules/farm/water-management.routes');
const farmDashboardRoutes=require('./modules/farm/dashboard.routes');
const pondManagementRoutes=require('./modules/farm/pond-management.routes');
const weightMonitoringRoutes=require('./modules/farm/weight-monitoring.routes');
const resourceManagementRoutes=require('./modules/farm/resource-management.routes');
function safeDiagnostic(value){
 if(typeof value!=='string')return undefined;
 return value.slice(0,500)
  .replace(/\bBearer\s+[^\s,;]+/gi,'Bearer [redacted]')
  .replace(/\b(password|access[_ -]?token|refresh[_ -]?token|service[_ -]?role[_ -]?key|secret)\s*[:=]\s*[^\s,;]+/gi,'$1=[redacted]')
  .replace(/https?:\/\/[^\s"']+/gi,'[url redacted]')
  .replace(/[\w.+-]+@[\w.-]+\.[A-Za-z]{2,}/g,'[email redacted]');
}
function apiErrorStatus(error){
 // PostgREST missing-relation/RPC errors are database-readiness failures even
 // when PostgREST itself reports HTTP 404 for the missing schema object.
 if(['PGRST202','PGRST205'].includes(error.code))return 503;
 return Number.isInteger(error.status)?error.status:500;
}
function createApp(){
 const app=express(),env=readEnv();
 // Vercel terminates requests behind one trusted proxy; keep local development direct.
 if(process.env.VERCEL==='1')app.set('trust proxy',1);
 const allowed=env.CORS_ORIGIN.split(',').map(v=>v.trim()).filter(Boolean);
 app.disable('x-powered-by');app.use(helmet());
 app.use(cors({origin(origin,cb){if(!origin||allowed.includes(origin))return cb(null,true);const e=new Error('Origin not allowed by CORS');e.status=403;return cb(e);},credentials:true}));
 app.use(express.json({limit:'32kb'}));app.use(express.urlencoded({extended:false,limit:'32kb'}));
 app.use('/api',rateLimit({windowMs:15*60*1000,limit:300,standardHeaders:'draft-8',legacyHeaders:false,validate:{forwardedHeader:false}}));
 app.get('/',(_req,res)=>res.json({success:true,message:'Aqua Gambia API',version:'1.0.0'}));
 app.use('/api/v1/health',healthRoutes);app.use('/api/v1/auth',authRoutes);
 app.use('/api/v1/admin',adminRoutes);app.use('/api/v1/farm',farmRoutes);app.use('/api/v1/farm/resources',resourceManagementRoutes);app.use('/api/v1/farm/staff',farmStaffRoutes);app.use('/api/v1/farm/water',waterManagementRoutes);app.use('/api/v1/farm/dashboard',farmDashboardRoutes);app.use('/api/v1/farm/pond-management',pondManagementRoutes);app.use('/api/v1/farm/weight-monitoring',weightMonitoringRoutes);app.use('/api/v1/farm/operations',farmOperationsRoutes);app.use('/api/v1/farm/assets',farmAssetsRoutes);app.use('/api/v1/farm/equipment',farmEquipmentRoutes);app.use('/api/v1/farm/transfers',farmTransferRoutes);app.use('/api/v1/farm/finance',farmFinanceRoutes);app.use('/api/v1/farm',farmHarvestSalesRoutes);
 app.use((_req,res)=>res.status(404).json({success:false,message:'API endpoint not found'}));
 app.use((error,_req,res,_next)=>{const status=apiErrorStatus(error);if(status>=500)console.error('API request failed',{status,code:typeof error.code==='string'?error.code:'INTERNAL',operation:typeof error.operation==='string'?error.operation:'unclassified',diagnostic:safeDiagnostic(error.message),details:safeDiagnostic(error.details),hint:safeDiagnostic(error.hint)});const safeMessages={400:'Request is invalid.',401:'Authentication required.',403:'Access denied.',404:'Resource not found.',409:'Request conflicts with the current state.',413:'Request body is too large.',415:'Unsupported content type.',429:'Too many requests.',503:'A required database object is unavailable. Verify the migration and PostgREST schema cache.'};const parserError=typeof error.type==='string'&&['entity.parse.failed','entity.too.large','encoding.unsupported','request.aborted','request.size.invalid'].includes(error.type);const message=['PGRST202','PGRST205'].includes(error.code)?safeMessages[503]:error.expose===true&&!parserError?error.message:status>=500?'Internal server error':safeMessages[status]||'Request failed.';res.status(status).json({success:false,message});});
 return app;
}

// Vercel's Node runtime expects the Express application as the module export.
// Keep createApp attached for the existing local server and Vercel adapter.
const app=createApp();
module.exports=app;
module.exports.createApp=createApp;
module.exports.safeDiagnostic=safeDiagnostic;
module.exports.apiErrorStatus=apiErrorStatus;
