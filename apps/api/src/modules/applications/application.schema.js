const {z}=require('zod');
const applicationSchema=z.object({
 farmName:z.string().trim().min(2).max(120),
 applicantName:z.string().trim().min(2).max(120),
 email:z.string().trim().email().max(254),
 phone:z.string().trim().min(6).max(30),
 location:z.string().trim().min(2).max(160),
 farmDescription:z.string().trim().max(2000).optional().default(''),
}).strict();
module.exports={applicationSchema};
