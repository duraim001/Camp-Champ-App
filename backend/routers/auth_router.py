import uuid
import json
import logging
import urllib.request
from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy.orm import Session
from database import get_db
from config import settings
from models.user import User
from models.teacher import Teacher
from models.faculty_request import FacultyAccountRequest
from models.department import Department
from schemas.auth_schemas import LoginRequest, LoginResponse, UserResponse
from schemas.faculty_schemas import FacultyRegistrationRequest, FacultyRequestResponse
from auth import hash_password, verify_password, create_access_token, get_current_user

router = APIRouter(prefix="/auth", tags=["Authentication"])

def sync_request_to_supabase(req_data: dict):
    try:
        url = f"{settings.SUPABASE_URL}/rest/v1/faculty_account_requests"
        headers = {
            "apikey": settings.SUPABASE_ANON_KEY,
            "Authorization": f"Bearer {settings.SUPABASE_ANON_KEY}",
            "Content-Type": "application/json",
            "Prefer": "resolution=merge-duplicates"
        }
        payload = {
            "full_name": req_data.get("full_name"),
            "email": req_data.get("email"),
            "phone": req_data.get("phone"),
            "employee_id": req_data.get("employee_id"),
            "department": req_data.get("department"),
            "designation": req_data.get("designation"),
            "degree": req_data.get("degree", "M.Tech"),
            "username": req_data.get("username"),
            "password_hash": req_data.get("password_hash"),
            "status": req_data.get("status", "PENDING")
        }
        data = json.dumps(payload).encode("utf-8")
        req = urllib.request.Request(url, data=data, headers=headers, method="POST")
        with urllib.request.urlopen(req, timeout=5) as response:
            logging.info(f"Synced faculty request {req_data.get('email')} to Supabase: {response.status}")
    except Exception as e:
        logging.warning(f"Supabase background sync notice: {e}")


@router.post("/register-faculty", response_model=dict)
def register_faculty(req: FacultyRegistrationRequest, db: Session = Depends(get_db)):
    clean_username = req.username.strip()
    clean_email = req.email.strip().lower()
    clean_emp_id = req.employee_id.strip().upper()

    # Check for existing user or teacher in database
    existing_user = db.query(User).filter(
        (User.username == clean_username) | (User.email == clean_email)
    ).first()
    if existing_user:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="A user with this username or email already exists."
        )

    existing_teacher = db.query(Teacher).filter(Teacher.employee_id == clean_emp_id).first()
    if existing_teacher:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="A faculty member with this Employee ID already exists."
        )

    # Check for pending request
    existing_req = db.query(FacultyAccountRequest).filter(
        (FacultyAccountRequest.username == clean_username) |
        (FacultyAccountRequest.employee_id == clean_emp_id) |
        (FacultyAccountRequest.email == clean_email)
    ).first()
    if existing_req:
        if existing_req.status == "PENDING":
            req_resp = FacultyRequestResponse.model_validate(existing_req).model_dump()
            return {
                "success": True,
                "message": "A pending faculty registration request with these details already exists.",
                "request_id": existing_req.id,
                "request": req_resp
            }
        elif existing_req.status == "APPROVED":
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="A faculty member with these credentials already exists."
            )

    # Generate permanent sequential FAC-XXXX request ID
    pwd_hash = hash_password(req.password)
    count = db.query(FacultyAccountRequest).count() + 1
    while True:
        candidate_id = f"FAC-{count:04d}"
        if not db.query(FacultyAccountRequest).filter(FacultyAccountRequest.id == candidate_id).first():
            request_id = candidate_id
            break
        count += 1

    new_request = FacultyAccountRequest(
        id=request_id,
        full_name=req.full_name.strip(),
        email=clean_email,
        phone=req.phone.strip(),
        employee_id=clean_emp_id,
        department=req.department.strip(),
        designation=req.designation.strip(),
        degree=req.degree.strip() if req.degree else "M.Tech",
        username=clean_username,
        password_hash=pwd_hash,
        status="PENDING"
    )

    db.add(new_request)
    db.commit()
    db.refresh(new_request)

    # Automatically sync to Supabase PostgreSQL cloud table
    sync_request_to_supabase({
        "full_name": new_request.full_name,
        "email": new_request.email,
        "phone": new_request.phone,
        "employee_id": new_request.employee_id,
        "department": new_request.department,
        "designation": new_request.designation,
        "degree": new_request.degree,
        "username": new_request.username,
        "password_hash": new_request.password_hash,
        "status": new_request.status
    })

    req_resp = FacultyRequestResponse.model_validate(new_request).model_dump()
    return {
        "success": True,
        "message": "Faculty registration request submitted successfully. Awaiting administrator approval.",
        "request_id": new_request.id,
        "request": req_resp
    }

from models.student import Student

@router.post("/login", response_model=LoginResponse)
def login(login_req: LoginRequest, db: Session = Depends(get_db)):
    clean_username = login_req.username.strip()
    user = db.query(User).filter(
        (User.username.ilike(clean_username)) | (User.email.ilike(clean_username))
    ).first()

    if not user:
        # Also check if username matches teacher employee ID
        teacher_match = db.query(Teacher).filter(
            Teacher.employee_id.ilike(clean_username)
        ).first()
        if teacher_match and teacher_match.user_id:
            user = db.query(User).filter(User.id == teacher_match.user_id).first()

    if not user:
        # Also check if username matches student register number or roll number
        student_match = db.query(Student).filter(
            (Student.register_number.ilike(clean_username)) |
            (Student.roll_number.ilike(clean_username))
        ).first()
        if student_match and student_match.user_id:
            user = db.query(User).filter(User.id == student_match.user_id).first()

    if not user:
        # Check if there is a pending or rejected registration request
        pending_req = db.query(FacultyAccountRequest).filter(
            (FacultyAccountRequest.username.ilike(clean_username)) |
            (FacultyAccountRequest.email.ilike(clean_username)) |
            (FacultyAccountRequest.employee_id.ilike(clean_username))
        ).first()
        if pending_req:
            if pending_req.status == "PENDING":
                raise HTTPException(
                    status_code=status.HTTP_403_FORBIDDEN,
                    detail=f"Your faculty account request ({pending_req.id}) is pending HOD approval. Please wait for the Head of Department to review your request."
                )
            elif pending_req.status == "REJECTED":
                raise HTTPException(
                    status_code=status.HTTP_403_FORBIDDEN,
                    detail=f"Your request ({pending_req.id}) was rejected. Reason: {pending_req.rejection_reason or 'Does not meet criteria'}"
                )

        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Invalid username or password."
        )

    if not verify_password(login_req.password, user.password_hash):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Invalid username or password."
        )

    if not user.is_active:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="This account has been deactivated. Please contact the administrator."
        )

    # Generate JWT
    token_data = {"sub": user.username, "role": user.role, "user_id": user.id}
    token = create_access_token(token_data)

    # Resolve details from teacher profile, student profile or user
    dept_name = None
    designation = None
    degree = None
    emp_id = None
    reg_no = None
    roll_no = None
    year = None
    section = None
    course = None
    semester = None
    phone = None
    att_pct = None

    if user.department:
        dept_name = user.department.code or user.department.name

    if user.teacher_profile:
        emp_id = user.teacher_profile.employee_id
        designation = user.teacher_profile.designation
        degree = user.teacher_profile.degree
        if user.teacher_profile.department:
            dept_name = user.teacher_profile.department.code or user.teacher_profile.department.name

    if user.student_profile:
        reg_no = user.student_profile.register_number
        roll_no = user.student_profile.roll_number
        year = user.student_profile.year
        section = user.student_profile.section
        course = user.student_profile.course
        semester = user.student_profile.semester
        phone = user.student_profile.phone
        att_pct = user.student_profile.attendance_percentage
        dept_name = user.student_profile.department

    user_resp = UserResponse(
        id=user.id,
        username=user.username,
        name=user.name,
        email=user.email,
        role=user.role,
        department=dept_name,
        designation=designation,
        degree=degree,
        employee_id=emp_id,
        register_number=reg_no,
        roll_number=roll_no,
        year=year,
        section=section,
        course=course,
        semester=semester,
        phone=phone,
        attendance_percentage=att_pct,
        is_active=user.is_active
    )

    return LoginResponse(success=True, token=token, user=user_resp)

@router.get("/me", response_model=UserResponse)
def get_current_user_profile(current_user: User = Depends(get_current_user)):
    dept_name = None
    designation = None
    degree = None
    emp_id = None
    reg_no = None
    roll_no = None
    year = None
    section = None
    course = None
    semester = None
    phone = None
    att_pct = None

    if current_user.department:
        dept_name = current_user.department.code or current_user.department.name

    if current_user.teacher_profile:
        emp_id = current_user.teacher_profile.employee_id
        designation = current_user.teacher_profile.designation
        degree = current_user.teacher_profile.degree
        if current_user.teacher_profile.department:
            dept_name = current_user.teacher_profile.department.code or current_user.teacher_profile.department.name

    if current_user.student_profile:
        reg_no = current_user.student_profile.register_number
        roll_no = current_user.student_profile.roll_number
        year = current_user.student_profile.year
        section = current_user.student_profile.section
        course = current_user.student_profile.course
        semester = current_user.student_profile.semester
        phone = current_user.student_profile.phone
        att_pct = current_user.student_profile.attendance_percentage
        dept_name = current_user.student_profile.department

    return UserResponse(
        id=current_user.id,
        username=current_user.username,
        name=current_user.name,
        email=current_user.email,
        role=current_user.role,
        department=dept_name,
        designation=designation,
        degree=degree,
        employee_id=emp_id,
        register_number=reg_no,
        roll_number=roll_no,
        year=year,
        section=section,
        course=course,
        semester=semester,
        phone=phone,
        attendance_percentage=att_pct,
        is_active=current_user.is_active
    )
        course=course,
        semester=semester,
        phone=phone,
        attendance_percentage=att_pct,
        is_active=current_user.is_active
    )
