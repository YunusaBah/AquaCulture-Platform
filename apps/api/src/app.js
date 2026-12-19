const express=require('express');
const cors=require('cors');
const helmet=require('helmet');
const {rateLimit}=require('express-rate-limit');
const {readEnv}=require('./config/env');
const healthRoutes=require('./routes/health.routes');
const authRoutes=require('./routes/auth.routes');
const applicationRoutes=require('./modules/applications/application.routes');
const adminRoutes=require('./modules/admin/admin.routes');
const adminPaymentRoutes=require('./modules/admin/admin-payment.routes');
const farmRoutes=require('./modules/farm/farm.routes');
const farmOperationsRoutes=require('./modules/farm/operations.routes');
function createApp(){
 const app=express(),env=readEnv();
 const allowed=env.CORS_ORIGIN.split(',').map(v=>v.trim()).filter(Boolean);
 app.disable('x-powered-by');app.use(helmet());
 app.use(cors({origin(origin,cb){if(!origin||allowed.includes(origin))return cb(null,true);const e=new Error('Origin not allowed by CORS');e.status=403;return cb(e);},credentials:true}));
 app.use(express.json({limit:'32kb'}));app.use(express.urlencoded({extended:false,limit:'32kb'}));
 app.use('/api',rateLimit({windowMs:15*60*1000,limit:300,standardHeaders:'draft-8',legacyHeaders:false}));
 app.get('/',(_req,res)=>res.json({success:true,message:'AquaCulture Platform API',version:'1.0.0'}));
 app.use('/api/v1/health',healthRoutes);app.use('/api/v1/auth',authRoutes);app.use('/api/v1/applications',applicationRoutes);
 app.use('/api/v1/admin',adminRoutes);app.use('/api/v1/admin',adminPaymentRoutes);app.use('/api/v1/farm',farmRoutes);app.use('/api/v1/farm/operations',farmOperationsRoutes);
 app.use((_req,res)=>res.status(404).json({success:false,message:'API endpoint not found'}));
 app.use((error,_req,res,_next)=>{const status=Number.isInteger(error.status)?error.status:500;if(status>=500)console.error('API error:',error.message);res.status(status).json({success:false,message:status>=500?'Internal server error':error.message});});
 return app;
}
module.exports={createApp};
