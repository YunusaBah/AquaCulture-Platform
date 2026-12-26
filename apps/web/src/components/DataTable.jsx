import { useMemo, useState } from 'react'

const pageSize = 10

/** Small reusable record table with bounded paging and explicit request states. */
export default function DataTable({ columns, rows = [], rowKey = 'id', loading = false, error = '', empty = 'No records yet.', onEdit, onDelete }) {
  const [page, setPage] = useState(1)
  const pageCount = Math.max(1, Math.ceil(rows.length / pageSize))
  const currentPage = Math.min(page, pageCount)
  const visibleRows = useMemo(() => rows.slice((currentPage - 1) * pageSize, currentPage * pageSize), [rows, currentPage])
  if (loading) return <div className="farm-table-state" role="status">Loading records…</div>
  if (error) return <div className="farm-table-state farm-table-error" role="alert">{error}</div>
  if (!rows.length) return <div className="farm-table-state">{empty}</div>
  return <div className="farm-table-wrap">
    <div className="table-responsive"><table className="table align-middle farm-data-table"><thead><tr>{columns.map(column => <th key={column.key} scope="col">{column.label}</th>)}{(onEdit || onDelete) && <th scope="col">Actions</th>}</tr></thead>
      <tbody>{visibleRows.map((row, index) => <tr key={row[rowKey] ?? index}>{columns.map(column => <td key={column.key}>{column.render ? column.render(row) : row[column.key]}</td>)}{(onEdit || onDelete) && <td className="farm-table-actions">{onEdit && <button type="button" className="btn btn-sm btn-outline-success" onClick={() => onEdit(row)}>Edit</button>}{onDelete && <button type="button" className="btn btn-sm btn-outline-danger" onClick={() => onDelete(row)}>Delete</button>}</td>}</tr>)}</tbody>
    </table></div>
    {pageCount > 1 && <nav className="farm-table-pagination" aria-label="Table pages"><button type="button" className="btn btn-sm btn-outline-success" disabled={currentPage === 1} onClick={() => setPage(value => Math.max(1, value - 1))}>Previous</button><span>Page {currentPage} of {pageCount}</span><button type="button" className="btn btn-sm btn-outline-success" disabled={currentPage === pageCount} onClick={() => setPage(value => Math.min(pageCount, value + 1))}>Next</button></nav>}
  </div>
}
