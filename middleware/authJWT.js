import jwt from 'jsonwebtoken';
import dotenv from 'dotenv';

dotenv.config();
const secret = process.env.JWT_SECRET;

//for playload with only user_id 
// Middleware to verify JWT and attach user info to req
export function verifyJWT(req, res, next) {
  const authHeader = req.headers.authorization;
  if (!authHeader || !authHeader.startsWith('Bearer ')) {
    return res.status(401).json({ error: 'No or invalid Authorization header' });
  }

  const token = authHeader.split(' ')[1];

  try {
    const decoded = jwt.verify(token, secret );
    req.user = decoded; // Expected to contain user_id
    next();
  } catch (err) {
    console.error('JWT verification failed:', err.message);
    return res.status(403).json({ error: 'Invalid or expired token' });
  }
}

/*
//for playload with access_token 
export function verifyJWT(req, res, next) {
  const authHeader = req.headers.authorization;
  console.log("Incoming Authorization header:", authHeader);

  if (!authHeader) return res.status(401).json({ error: 'Token required' });

  //const token = authHeader.split(' ')[1];
  const token = authHeader && authHeader.split(' ')[1];
  if (!token) return res.status(401).json({ error: 'Token malformed' });

  try {
    console.log("Decoded token :", jwt.decode(token));
    req.user = jwt.verify(token, process.env.JWT_SECRET);
    next();
  } catch (err) {
    console.error("JWT verification failed:", err);
    return res.status(401).json({ error: 'Invalid token' });
  }
}
*/
