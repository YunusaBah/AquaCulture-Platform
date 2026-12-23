import { lazy, Suspense } from 'react'
import { Route, Routes } from 'react-router-dom'
import './App.css'
import { ToastProvider } from './components/ToastProvider.jsx'

const AdminPage = lazy(() => import('./pages/AdminPage.jsx'))
const AuthCallbackPage = lazy(() => import('./pages/AuthCallbackPage.jsx'))
const FarmPage = lazy(() => import('./pages/FarmPage.jsx'))
const MarketplacePage = lazy(() => import('./pages/MarketplacePage.jsx'))
const PublicHome = lazy(() => import('./pages/PublicHome.jsx'))

function App() {
  return <ToastProvider><Suspense fallback={<main className="container py-5 text-center" role="status">Loading workspace…</main>}><Routes><Route path="/auth/callback" element={<AuthCallbackPage />} /><Route path="/control/sign-in" element={<AdminPage />} /><Route path="/farm/*" element={<FarmPage />} /><Route path="/marketplace/products/:listingId" element={<MarketplacePage />} /><Route path="/marketplace/*" element={<MarketplacePage />} /><Route path="*" element={<PublicHome />} /></Routes></Suspense></ToastProvider>
}

export default App
