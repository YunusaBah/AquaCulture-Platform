import './FormRows.css'

/** Render compact, aligned fields for farm record forms. */
export default function FormRows({ fields, className = '' }) {
  return <div className={`farm-form-rows ${className}`.trim()}>
    {fields.map(({ name, label, control, error, required = false }) => <div className="farm-form-row" key={name}>
      <label className="farm-form-label" htmlFor={name}>{label}{required && <span aria-hidden="true"> *</span>}</label>
      <div className="farm-form-control">
        {control}
        {error && <small className="farm-form-error" id={`${name}-error`} role="alert">{error}</small>}
      </div>
    </div>)}
  </div>
}
