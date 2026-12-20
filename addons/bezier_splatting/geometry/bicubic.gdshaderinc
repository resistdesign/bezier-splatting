// Row-major Bernstein coefficients: rows are v, columns are u.
vec4 bezier_weights(float t) {
	float a = 1.0-t;
	return vec4(a*a*a,3.0*t*a*a,3.0*t*t*a,t*t*t);
}
vec4 bezier_first(float t) {
	float a = 1.0-t;
	return vec4(-3.0*a*a,3.0*a*a-6.0*t*a,6.0*t*a-3.0*t*t,3.0*t*t);
}
vec4 bezier_second(float t) {
	return vec4(6.0*(1.0-t),18.0*t-12.0,6.0-18.0*t,6.0*t);
}
// Each matrix column stores a v-row. The same layout works for scalar or XYZ channels.
float bezier_tensor(mat4 rows, vec4 u, vec4 v) {
	return dot(vec4(dot(rows[0],u),dot(rows[1],u),dot(rows[2],u),dot(rows[3],u)),v);
}
vec4 bezier_jet0(mat4 rows, vec2 uv) {
	vec4 u=bezier_weights(uv.x), v=bezier_weights(uv.y);
	vec4 du=bezier_first(uv.x), dv=bezier_first(uv.y);
	return vec4(bezier_tensor(rows,u,v),bezier_tensor(rows,du,v),
		bezier_tensor(rows,u,dv),bezier_tensor(rows,bezier_second(uv.x),v));
}
vec2 bezier_jet1(mat4 rows, vec2 uv) {
	return vec2(bezier_tensor(rows,bezier_first(uv.x),bezier_first(uv.y)),
		bezier_tensor(rows,bezier_weights(uv.x),bezier_second(uv.y)));
}
float bezier_horner(vec4 row,float t) {
	return ((row.w*t+row.z)*t+row.y)*t+row.x;
}
float bezier_power(mat4 rows, vec2 uv) {
	return bezier_horner(vec4(bezier_horner(rows[0],uv.x),bezier_horner(rows[1],uv.x),
		bezier_horner(rows[2],uv.x),bezier_horner(rows[3],uv.x)),uv.y);
}
vec3 bezier_oriented_normal(vec3 du, vec3 dv,float orientation) {
	float a=max(abs(du.x),max(abs(du.y),abs(du.z)));
	float b=max(abs(dv.x),max(abs(dv.y),abs(dv.z)));
	if (a==0.0 || b==0.0) return vec3(0.0);
	vec3 n=cross(normalize(du/a),normalize(dv/b));
	float magnitude=length(n);
	return magnitude>1e-12 ? orientation*n/magnitude : vec3(0.0);
}
float bezier_power_derivative_1d(vec4 row, float t, int order) {
	if (order==2) return 6.0*row.w*t+2.0*row.z;
	if (order==1) return (3.0*row.w*t+2.0*row.z)*t+row.y;
	return bezier_horner(row,t);
}
float bezier_power_partial(mat4 rows,vec2 uv,int du,int dv) {
	vec4 values=vec4(
		bezier_power_derivative_1d(rows[0],uv.x,du),
		bezier_power_derivative_1d(rows[1],uv.x,du),
		bezier_power_derivative_1d(rows[2],uv.x,du),
		bezier_power_derivative_1d(rows[3],uv.x,du));
	return bezier_power_derivative_1d(values,uv.y,dv);
}
