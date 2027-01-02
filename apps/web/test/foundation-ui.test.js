import test from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import { toastAccessibility } from '../src/components/toast-accessibility.js'

const source=relative=>fs.readFileSync(path.join(import.meta.dirname,'../src',relative),'utf8')

test('toast provider keeps accessible, dismissible feedback',()=>{
 const markup=source('components/ToastProvider.jsx')
 assert.match(markup,/aria-label="Dismiss notification"/)
 for(const type of ['error','network','validation','authentication'])assert.deepEqual(toastAccessibility(type),{role:'alert','aria-live':'assertive'})
})

test('public home is the only unauthenticated page and exposes the requested sections',()=>{
 const app=source('App.jsx'),home=source('pages/PublicHome.jsx')
 for(const label of ['Home','About Us','Products','Services','Gallery','Contact'])assert.match(home,new RegExp(`\\['[^']+', '${label}'\\]`))
 assert.match(home,/Aqua Gambia/)
 assert.match(home,/Quality fish farming/)
 assert.match(home,/aria-hidden=\{mobileNavigation && !menuOpen\}/)
 assert.match(home,/tabIndex=\{mobileNavigation && !menuOpen \? -1 : 0\}/)
 assert.match(home,/pointerdown', closeOutside/)
 assert.match(app,/path="\/farm\/\*" element=\{<FarmPage \/>\}/)
 assert.match(app,/path="\*" element=\{<PublicHome \/>\}/)
 assert.doesNotMatch(app,/AdminPage|MarketplacePage|applications|marketplace/)
})

test('public desktop and mobile navigation expose Login without public account creation',()=>{
 const app=source('App.jsx'),home=source('pages/PublicHome.jsx'),styles=fs.readFileSync(path.join(import.meta.dirname,'../src/public-business.css'),'utf8'),farm=source('pages/FarmPage.jsx')
 assert.match(home,/<a className="public-nav-login" href="\/farm"[^>]*>Login<\/a>/)
 assert.match(home,/className=\{`public-nav-links\$\{menuOpen \? ' is-open' : ''\}`\}/)
 assert.match(home,/tabIndex=\{mobileNavigation && !menuOpen \? -1 : 0\} onClick=\{closeMenu\}>Login/)
 assert.match(styles,/\.public-nav-links a\.public-nav-login/)
 assert.match(styles,/@media\(max-width:960px\)\{\.public-nav-links a\.public-nav-login/)
 assert.match(app,/path="\/farm\/\*" element=\{<FarmPage \/>\}/)
 assert.match(farm,/supabase\.auth\.signInWithPassword/)
 assert.doesNotMatch(home,/Sign ?Up|Register|registration|create account/i)
 assert.doesNotMatch(app,/signup|register|registration/i)
})

test('private farm workspace uses sign-in and presents one farm dashboard navigation',()=>{
 const farm=source('pages/FarmPage.jsx'),app=source('App.jsx')
 for(const label of ['Home / Overview','Ponds','Pumps & Equipment','Inventory','Fish Transfers','Feeding','Mortality','Water Quality','Cash & Finance','Sales','Harvest','Budgets','Reports','Staff & Access','Website Management'])assert.ok(farm.includes(`label: '${label}'`),label)
 assert.match(farm,/supabase\.auth\.signInWithPassword/)
 assert.match(farm,/AdminStaffAccess request=\{adminRequest\}/)
 assert.doesNotMatch(farm,/api\/v1\/marketplace|notificationWrapRef|loadNotifications/)
 assert.doesNotMatch(app,/path="\/admin/)
})

test('fish population stays on the overview and is not a separate navigation module',()=>{
 const farm=source('pages/FarmPage.jsx'),dashboard=source('pages/FarmDashboard.jsx')
 assert.doesNotMatch(farm,/label: 'Fish Population'/)
 assert.match(dashboard,/Live fish by pond/)
 assert.match(dashboard,/pond_population/)
})

test('pond and weight monitoring modules use farm records and expose safe production controls',()=>{
 const farm=source('pages/FarmPage.jsx'),ponds=source('pages/PondsModule.jsx'),weights=source('pages/WeightMonitoring.jsx')
 assert.match(farm,/PondsModule call=\{request\}/)
 assert.match(farm,/WeightMonitoring call=\{request\}/)
 for(const label of ['Pond ID','Available Capacity','Active Batches','Batch History','Initial Average Weight','Target Harvest Weight'])assert.ok(ponds.includes(label),label)
 for(const label of ['Average Fish Weight Trend','Total Sample Weight','Individual Fish Weights','Calculated average','Harvest Estimate'])assert.ok(weights.includes(label),label)
 assert.match(ponds,/batch and starting weight were recorded/)
 assert.match(weights,/Number of Fish Weighed/)
})

test('Home overview presents real filtered farm metrics, configured alerts, activity and responsive chart states',()=>{
 const dashboard=source('pages/FarmDashboard.jsx')
 for(const label of ['Fish population','Ponds with fish','Fish stocked','Feed used','Mortality','Stock cost basis','Total income','Total expenses','Cash balance','Estimated live fish population','Income and expenses','Completed batch survival','Configured water quality alerts','Recent farm activity','Daily feed consumption','Mortality trend','Harvest trend','Live fish by pond'])assert.ok(dashboard.includes(label),label)
 assert.match(dashboard,/population_trend/)
 assert.match(dashboard,/cash_performance/)
 assert.match(dashboard,/batch_survival/)
 assert.match(dashboard,/call\('\/operations\/activity'\)/)
 assert.match(dashboard,/call\('\/water\/management'\)/)
 assert.match(dashboard,/id="dashboard-from"/)
 assert.match(dashboard,/id="dashboard-to"/)
 assert.match(dashboard,/id="dashboard-pond"/)
})

test('farm operation modal retains unsaved field values when reopened',()=>{
 const operations=source('pages/FarmOperations.jsx')
 assert.match(operations,/formDrafts\.current\[activeForm\.key\]/)
 assert.match(operations,/event\.target\.form/)
})

test('cash and finance keeps farm ledger summaries and reversals',()=>{
 const finance=source('pages/FarmCashFinance.jsx')
 assert.match(finance,/Net cash movement/)
 assert.match(finance,/not profit/)
 assert.match(finance,/cash-transactions\/\$\{reversal\.id\}\/reverse/)
})

test('inventory, feeding, and production costs are distinct farm modules backed by API records',()=>{
 const farm=source('pages/FarmPage.jsx'),inventory=source('pages/InventoryModule.jsx'),feeding=source('pages/FeedingModule.jsx'),costs=source('pages/ProductionCostsModule.jsx')
 for(const label of ['Inventory','Feeding','Production Costs'])assert.ok(farm.includes(`label: '${label}'`),label)
 assert.match(farm,/InventoryModule call=\{request\}/)
 assert.match(farm,/FeedingModule call=\{request\}/)
 assert.match(farm,/ProductionCostsModule call=\{request\}/)
 assert.match(inventory,/resources\/inventory/)
 assert.match(feeding,/resources\/feeding/)
 assert.match(feeding,/Add Feed Size/)
 assert.match(costs,/resources\/production-costs/)
 assert.match(costs,/operations\/production-costs/)
 assert.match(costs,/Production Batch Costs/)
 assert.match(costs,/does not create a Cash/)
})

test('assets and startup recovery use authenticated farm APIs with real records',()=>{
 const farm=source('pages/FarmPage.jsx'),assets=source('pages/AssetDepreciationModule.jsx')
 assert.match(farm,/label: 'Assets & Depreciation'/)
 assert.match(farm,/AssetDepreciationModule request=\{request\}/)
 assert.match(assets,/\/assets\/depreciation\/post/)
 assert.match(assets,/\/assets\/recovery/)
 for(const label of ['Original asset value','Current book value','Accumulated depreciation','Monthly depreciation','Startup Capital Recovery','Depreciation history','Maintenance history'])assert.ok(assets.includes(label),label)
 assert.match(assets,/No startup recovery policy has been configured/)
 assert.doesNotMatch(assets,/mock|sample data|illustrative/i)
})

test('administrator account and farm membership secure staff management',()=>{
 const staff=source('pages/AdminStaffAccess.jsx'),admin=fs.readFileSync(path.join(import.meta.dirname,'../../../apps/api/src/modules/admin/admin.routes.js'),'utf8')
 assert.match(staff,/Staff &amp; Access/)
 assert.match(admin,/router\.use\(authenticate,authorizeAdmin\)/)
 assert.match(admin,/admin_create_farm_staff_invitation/)
 assert.match(admin,/admin_authorize_existing_farm_staff/)
 assert.match(admin,/role:z\.enum\(\['MANAGER','WORKER'\]\)/)
})
