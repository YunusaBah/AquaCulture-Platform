const express=require('express');
const {requireAuth}=require('../middleware/auth.middleware');
const router=express.Router();
router.get('/me',requireAuth,(req,res)=>{
 const {id,email,created_at}=req.auth.user;
 res.json({success:true,user:{id,email,createdAt:created_at}});
});
module.exports=router;
